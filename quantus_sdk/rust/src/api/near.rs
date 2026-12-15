//! NEAR transactions for the cold wallet: decode for display, sign with an
//! ML-DSA-65 account.
//!
//! NEAR accepts FIPS 204 ML-DSA-65 access keys and signatures from protocol
//! version 85. A cold-wallet request (signing envelope v2, see
//! `signing_request.dart`) carries the borsh-encoded `TransactionV0` raw, so
//! the device can show every action before signing. The device signs
//! `SHA-256(borsh(tx))` as a *pure* ML-DSA-65 signature with an **empty**
//! context — NEAR verifies without one, so [`crate::signing_context`] must
//! not be applied here — and answers `signature[3309] ‖ public_key[1952]`,
//! the same shape as a Quantus extrinsic response.
//!
//! The wire layout mirrors nearcore (`core/primitives/src/transaction.rs`,
//! `core/crypto/src/signature.rs`) and quantus-cli's `near::protocol`. Enum
//! variants are borsh u8 tags in declaration order; every position must stay.

use crate::api::crypto::{DilithiumScheme, Keypair};
use borsh::{BorshDeserialize, BorshSerialize};
use qp_rusty_crystals_dilithium::ml_dsa_65;
use qp_rusty_crystals_hdwallet::SensitiveBytes32;
use sha2::{Digest, Sha256};
use sha3::Sha3_256;

pub const ML_DSA_65_PUBLIC_KEY_LEN: usize = 1952;
pub const ML_DSA_65_SIGNATURE_LEN: usize = 3309;

/// Domain-separation tag nearcore hashes before the raw public key to form
/// the on-chain access-key handle (`ml-dsa-65-hash:` text form).
const ML_DSA_65_HANDLE_DOMAIN_TAG: &[u8] = b"near:ml-dsa-65-pubkey-hash:v1";

// ---- borsh wire types -------------------------------------------------------

#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
enum WirePublicKey {
    Ed25519([u8; 32]),
    Secp256k1(Box<[u8; 64]>),
    MlDsa65(Box<[u8; ML_DSA_65_PUBLIC_KEY_LEN]>),
}

impl WirePublicKey {
    fn text(&self) -> String {
        match self {
            WirePublicKey::Ed25519(b) => format!("ed25519:{}", bs58::encode(b).into_string()),
            WirePublicKey::Secp256k1(b) => {
                format!("secp256k1:{}", bs58::encode(b.as_ref()).into_string())
            }
            WirePublicKey::MlDsa65(b) => {
                format!("ml-dsa-65:{}", bs58::encode(b.as_ref()).into_string())
            }
        }
    }

    fn bytes(&self) -> Vec<u8> {
        match self {
            WirePublicKey::Ed25519(b) => b.to_vec(),
            WirePublicKey::Secp256k1(b) => b.to_vec(),
            WirePublicKey::MlDsa65(b) => b.to_vec(),
        }
    }

    /// The key as an account lists it: an ML-DSA-65 key by its hash, the
    /// others as they are.
    fn handle_text(&self) -> Result<String, String> {
        match self {
            WirePublicKey::MlDsa65(b) => near_public_key_handle(b.to_vec()),
            other => Ok(other.text()),
        }
    }
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
struct WireAccessKey {
    nonce: u64,
    permission: WireAccessKeyPermission,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
enum WireAccessKeyPermission {
    FunctionCall(WireFunctionCallPermission),
    FullAccess,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
struct WireFunctionCallPermission {
    allowance: Option<u128>,
    receiver_id: String,
    method_names: Vec<String>,
}

/// Tags 8 to 14 (delegate actions, global contracts, gas keys) are left out,
/// so a transaction that carries one does not decode.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
#[borsh(use_discriminant = true)]
#[repr(u8)]
enum WireAction {
    CreateAccount,
    DeployContract {
        code: Vec<u8>,
    },
    FunctionCall {
        method_name: String,
        args: Vec<u8>,
        gas: u64,
        deposit: u128,
    },
    Transfer {
        deposit: u128,
    },
    Stake {
        stake: u128,
        public_key: WirePublicKey,
    },
    AddKey {
        public_key: WirePublicKey,
        access_key: WireAccessKey,
    },
    DeleteKey {
        public_key: WirePublicKey,
    },
    DeleteAccount {
        beneficiary_id: String,
    },
    /// NEP-655: creates the universal account whose id is the hash of
    /// `raw_state_init`.
    UniversalStateInit {
        raw_state_init: Vec<u8>,
        deposit: u128,
    } = 15,
}

/// nearcore `TransactionV0`: the signable body wallets produce.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
struct WireTransaction {
    signer_id: String,
    public_key: WirePublicKey,
    nonce: u64,
    receiver_id: String,
    block_hash: [u8; 32],
    actions: Vec<WireAction>,
}

/// NEP-366 `DelegateAction`: what an account signs so that a relayer submits
/// its actions and pays for them. [`WireAction`] has no delegate variant, so
/// a delegate action inside another does not decode, as nearcore requires.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
struct WireDelegateAction {
    sender_id: String,
    receiver_id: String,
    actions: Vec<WireAction>,
    nonce: u64,
    max_block_height: u64,
    public_key: WirePublicKey,
}

/// NEP-413 `Payload`: an off-chain message for one recipient.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Eq, BorshSerialize, BorshDeserialize)]
struct WireMessage {
    message: String,
    nonce: [u8; 32],
    recipient: String,
    callback_url: Option<String>,
}

/// What a NEAR request asks this device to sign.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NearPayloadKind {
    /// A borsh `TransactionV0`.
    Transaction,
    /// A borsh NEP-366 `DelegateAction`, the body of a meta transaction.
    DelegateAction,
    /// A borsh NEP-413 `Payload`, an off-chain message.
    Message,
}

impl NearPayloadKind {
    /// The tag hashed in front of anything that is not a transaction, so a
    /// signature over one kind is never valid as another: 2^30 + 366 for a
    /// delegate action, 2^31 + 413 for a message. A transaction starts with
    /// the length of its signer id, at most 64, so it collides with neither.
    fn discriminant(self) -> Option<u32> {
        match self {
            NearPayloadKind::Transaction => None,
            NearPayloadKind::DelegateAction => Some((1 << 30) + 366),
            NearPayloadKind::Message => Some((1 << 31) + 413),
        }
    }

    /// The 32 bytes NEAR signs and verifies for `payload`.
    fn hash(self, payload: &[u8]) -> [u8; 32] {
        let mut hasher = Sha256::new();
        if let Some(discriminant) = self.discriminant() {
            hasher.update(discriminant.to_le_bytes());
        }
        hasher.update(payload);
        hasher.finalize().into()
    }

    fn noun(self) -> &'static str {
        match self {
            NearPayloadKind::Transaction => "Transaction",
            NearPayloadKind::DelegateAction => "Delegate action",
            NearPayloadKind::Message => "Message",
        }
    }
}

// ---- Dart-facing model -------------------------------------------------------

/// The kind of a [`NearAction`]. Everything but `Transfer` and
/// `FunctionCall` changes who controls the account or what code it runs.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum NearActionKind {
    CreateAccount,
    DeployContract,
    FunctionCall,
    #[default]
    Transfer,
    Stake,
    AddKey,
    DeleteKey,
    DeleteAccount,
    UniversalStateInit,
}

/// One action of a NEAR transaction, flattened for display. Which fields are
/// set depends on [`NearAction::kind`]; amounts are yoctoNEAR (24 decimals)
/// and keys are NEAR text form (`<scheme>:<base58>`).
///
/// A flat struct rather than an enum with payloads: that keeps the Dart side
/// a plain class instead of a generated sealed hierarchy.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct NearAction {
    pub kind: NearActionKind,
    /// `FunctionCall`: the method; `DeleteAccount`: the beneficiary;
    /// `AddKey` (function-call key): the contract the key may call;
    /// `UniversalStateInit`: the account it creates.
    pub target: Option<String>,
    /// `FunctionCall`: raw call arguments (usually JSON).
    pub args: Option<Vec<u8>>,
    /// `FunctionCall`: prepaid gas.
    pub gas: Option<u64>,
    /// `Transfer`/`FunctionCall`/`UniversalStateInit`: attached deposit;
    /// `Stake`: staked amount; `AddKey` (function-call key): gas allowance,
    /// `None` = unlimited.
    pub amount: Option<u128>,
    /// `Stake`/`AddKey`/`DeleteKey`: the key concerned;
    /// `UniversalStateInit`: the handle of the one key the account starts
    /// with (`ml-dsa-65-hash:<base58>` for an ML-DSA-65 key).
    pub public_key: Option<String>,
    /// `AddKey`: whether the key gets full access.
    pub full_access: bool,
    /// `AddKey` (function-call key): the methods it may call; empty = any.
    pub method_names: Vec<String>,
    /// `DeployContract`: size of the code blob.
    pub code_len: Option<u32>,
    /// `DeployContract`: SHA-256 of the code, how NEAR identifies contract
    /// code, so a signer can compare it with the artifact they meant to deploy.
    pub code_hash: Option<Vec<u8>>,
}

impl From<&WireAction> for NearAction {
    fn from(action: &WireAction) -> Self {
        match action {
            WireAction::CreateAccount => NearAction {
                kind: NearActionKind::CreateAccount,
                ..Default::default()
            },
            WireAction::DeployContract { code } => NearAction {
                kind: NearActionKind::DeployContract,
                code_len: Some(code.len() as u32),
                code_hash: Some(Sha256::digest(code).to_vec()),
                ..Default::default()
            },
            WireAction::FunctionCall {
                method_name,
                args,
                gas,
                deposit,
            } => NearAction {
                kind: NearActionKind::FunctionCall,
                target: Some(method_name.clone()),
                args: Some(args.clone()),
                gas: Some(*gas),
                amount: Some(*deposit),
                ..Default::default()
            },
            WireAction::Transfer { deposit } => NearAction {
                kind: NearActionKind::Transfer,
                amount: Some(*deposit),
                ..Default::default()
            },
            WireAction::Stake { stake, public_key } => NearAction {
                kind: NearActionKind::Stake,
                amount: Some(*stake),
                public_key: Some(public_key.text()),
                ..Default::default()
            },
            WireAction::AddKey {
                public_key,
                access_key,
            } => match &access_key.permission {
                WireAccessKeyPermission::FullAccess => NearAction {
                    kind: NearActionKind::AddKey,
                    public_key: Some(public_key.text()),
                    full_access: true,
                    ..Default::default()
                },
                WireAccessKeyPermission::FunctionCall(p) => NearAction {
                    kind: NearActionKind::AddKey,
                    public_key: Some(public_key.text()),
                    full_access: false,
                    target: Some(p.receiver_id.clone()),
                    amount: p.allowance,
                    method_names: p.method_names.clone(),
                    ..Default::default()
                },
            },
            WireAction::DeleteKey { public_key } => NearAction {
                kind: NearActionKind::DeleteKey,
                public_key: Some(public_key.text()),
                ..Default::default()
            },
            WireAction::DeleteAccount { beneficiary_id } => NearAction {
                kind: NearActionKind::DeleteAccount,
                target: Some(beneficiary_id.clone()),
                ..Default::default()
            },
            WireAction::UniversalStateInit {
                raw_state_init,
                deposit,
            } => NearAction {
                kind: NearActionKind::UniversalStateInit,
                target: Some(universal_account_id(raw_state_init)),
                public_key: key_only_handle(raw_state_init).ok(),
                amount: Some(*deposit),
                ..Default::default()
            },
        }
    }
}

/// The borsh of `UniversalStateInit::V1` (NEP-655) in front of the one key
/// handle of an account that starts with that key and nothing else: version
/// 0, no contract, no storage entries, one access key.
const KEY_ONLY_STATE_INIT_PREFIX: [u8; 10] = [0, 0, 0, 0, 0, 0, 1, 0, 0, 0];

/// `PublicKeyHandle` tag of an ML-DSA-65 key, which the chain stores by hash.
const ML_DSA_65_HANDLE_TAG: u8 = 3;

/// The key handle a key-only state init commits to, in NEAR text form.
/// Refuses any other state init: one with a contract, storage or several keys
/// gives control this device cannot show in full.
fn key_only_handle(raw_state_init: &[u8]) -> Result<String, String> {
    let unsupported = || {
        "Only a universal state init with one key, no contract and no storage is supported"
            .to_string()
    };
    let handle = raw_state_init
        .strip_prefix(&KEY_ONLY_STATE_INIT_PREFIX)
        .ok_or_else(unsupported)?;
    let (scheme, key) = match handle.split_first() {
        Some((0, key)) if key.len() == 32 => ("ed25519", key),
        Some((1, key)) if key.len() == 64 => ("secp256k1", key),
        Some((&ML_DSA_65_HANDLE_TAG, key)) if key.len() == 32 => ("ml-dsa-65-hash", key),
        _ => return Err(unsupported()),
    };
    Ok(format!("{scheme}:{}", bs58::encode(key).into_string()))
}

/// NEP-655: `0u` and the SHA3-256 of the state init in lowercase Crockford
/// base32, 54 characters. The network creates the account only from the state
/// init its id is the hash of.
fn universal_account_id(raw_state_init: &[u8]) -> String {
    const ALPHABET: &[u8; 32] = b"0123456789abcdefghjkmnpqrstvwxyz";
    let mut id = String::from("0u");
    let (mut buffer, mut bits) = (0u32, 0);
    for byte in Sha3_256::digest(raw_state_init) {
        buffer = (buffer << 8) | u32::from(byte);
        bits += 8;
        while bits >= 5 {
            bits -= 5;
            id.push(ALPHABET[((buffer >> bits) & 31) as usize] as char);
        }
    }
    id.push(ALPHABET[((buffer << (5 - bits)) & 31) as usize] as char);
    id
}

/// A decoded NEAR transaction, or the NEP-366 delegate action of a meta
/// transaction, ready to display.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NearTransaction {
    pub signer_id: String,
    /// The key that must sign, in NEAR text form.
    pub public_key: String,
    /// Raw bytes of that key; compare against a [`Keypair::public_key`].
    pub public_key_bytes: Vec<u8>,
    /// Whether the signing key is ML-DSA-65 — the only scheme a Quantus
    /// account can sign for.
    pub signs_with_ml_dsa_65: bool,
    pub nonce: u64,
    pub receiver_id: String,
    /// Base58, as NEAR tooling prints it. Empty for a delegate action, which
    /// names no block.
    pub block_hash: String,
    /// A delegate action only: the last block height a relayer may submit it
    /// at.
    pub max_block_height: Option<u64>,
    /// What gets signed. For a transaction, SHA-256 of its bytes, which is
    /// also the id the NEAR RPC reports (as base58) once submitted.
    pub hash: Vec<u8>,
    pub actions: Vec<NearAction>,
}

/// A decoded NEP-413 message, ready to display. Its fields are free text the
/// requesting app chose, so none of them is an account id this device checked.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NearMessage {
    pub message: String,
    /// The 32 bytes the requesting app chose so the signature cannot be
    /// replayed.
    pub nonce: Vec<u8>,
    /// Who the message is for, as the requesting app named it: an account id
    /// or a domain.
    pub recipient: String,
    pub callback_url: Option<String>,
    /// SHA-256 of the NEP-413 tag and the payload bytes: what gets signed.
    pub hash: Vec<u8>,
}

/// `signer_id` signs `actions` for `receiver_id` with `key`.
fn check_actions(
    actions: &[WireAction],
    signer_id: &str,
    receiver_id: &str,
    key: &WirePublicKey,
) -> Result<(), String> {
    for action in actions {
        match action {
            // The network creates only the account the state init describes,
            // and lets an account activate itself only with a key it commits.
            WireAction::UniversalStateInit { raw_state_init, .. } => {
                let committed = key_only_handle(raw_state_init)?;
                let described = universal_account_id(raw_state_init);
                if described != receiver_id {
                    return Err(format!(
                        "The state init describes account {described}, not the receiver {receiver_id}"
                    ));
                }
                if signer_id == receiver_id && committed != key.handle_text()? {
                    return Err(format!(
                        "The state init gives {receiver_id} the key {committed}, not the key that signs"
                    ));
                }
            }
            WireAction::DeleteAccount { beneficiary_id } => {
                check_account_id("beneficiary", beneficiary_id)?
            }
            WireAction::AddKey { access_key, .. } => {
                if let WireAccessKeyPermission::FunctionCall(p) = &access_key.permission {
                    check_account_id("key receiver", &p.receiver_id)?
                }
            }
            _ => {}
        }
    }
    Ok(())
}

fn decode_wire(bytes: &[u8]) -> Result<WireTransaction, String> {
    let wire: WireTransaction =
        borsh::from_slice(bytes).map_err(|e| format!("Not a borsh NEAR transaction: {e}"))?;
    check_account_id("signer", &wire.signer_id)?;
    check_account_id("receiver", &wire.receiver_id)?;
    check_actions(
        &wire.actions,
        &wire.signer_id,
        &wire.receiver_id,
        &wire.public_key,
    )?;
    Ok(wire)
}

fn decode_wire_delegate(bytes: &[u8]) -> Result<WireDelegateAction, String> {
    let wire: WireDelegateAction =
        borsh::from_slice(bytes).map_err(|e| format!("Not a borsh NEAR delegate action: {e}"))?;
    check_account_id("sender", &wire.sender_id)?;
    check_account_id("receiver", &wire.receiver_id)?;
    check_actions(
        &wire.actions,
        &wire.sender_id,
        &wire.receiver_id,
        &wire.public_key,
    )?;
    Ok(wire)
}

fn decode_wire_message(bytes: &[u8]) -> Result<WireMessage, String> {
    borsh::from_slice(bytes).map_err(|e| format!("Not a borsh NEAR message: {e}"))
}

/// The key `payload` says must sign it, once it decodes as `kind`. A message
/// names none.
fn declared_key(kind: NearPayloadKind, payload: &[u8]) -> Result<Option<WirePublicKey>, String> {
    Ok(match kind {
        NearPayloadKind::Transaction => Some(decode_wire(payload)?.public_key),
        NearPayloadKind::DelegateAction => Some(decode_wire_delegate(payload)?.public_key),
        NearPayloadKind::Message => {
            decode_wire_message(payload)?;
            None
        }
    })
}

/// NEAR's account id rules: 2–64 chars of `a-z 0-9 _ - .`, separators never
/// doubled or at either end of a part. The chain refuses anything else, and
/// the check also keeps every account id shown to a signer plain ASCII.
fn check_account_id(role: &str, id: &str) -> Result<(), String> {
    let valid = (2..=64).contains(&id.len())
        && id.split('.').all(|part| {
            !part.is_empty()
                && !part.starts_with(['-', '_'])
                && !part.ends_with(['-', '_'])
                && !part.contains("--")
                && !part.contains("__")
                && !part.contains("-_")
                && !part.contains("_-")
                && part
                    .bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'_')
        });
    if valid {
        Ok(())
    } else {
        Err(format!("Not a NEAR account id ({role}): {id:?}"))
    }
}

/// Decode a borsh `TransactionV0`. Refuses trailing bytes.
#[flutter_rust_bridge::frb(sync)]
pub fn decode_near_transaction(transaction: Vec<u8>) -> Result<NearTransaction, String> {
    let wire = decode_wire(&transaction)?;
    Ok(NearTransaction {
        signer_id: wire.signer_id.clone(),
        public_key: wire.public_key.text(),
        public_key_bytes: wire.public_key.bytes(),
        signs_with_ml_dsa_65: matches!(wire.public_key, WirePublicKey::MlDsa65(_)),
        nonce: wire.nonce,
        receiver_id: wire.receiver_id.clone(),
        block_hash: bs58::encode(wire.block_hash).into_string(),
        max_block_height: None,
        hash: NearPayloadKind::Transaction.hash(&transaction).to_vec(),
        actions: wire.actions.iter().map(NearAction::from).collect(),
    })
}

/// Decode a borsh NEP-366 `DelegateAction`. Its sender is the signer.
/// Refuses trailing bytes and a delegate action inside another.
#[flutter_rust_bridge::frb(sync)]
pub fn decode_near_delegate_action(delegate_action: Vec<u8>) -> Result<NearTransaction, String> {
    let wire = decode_wire_delegate(&delegate_action)?;
    Ok(NearTransaction {
        signer_id: wire.sender_id.clone(),
        public_key: wire.public_key.text(),
        public_key_bytes: wire.public_key.bytes(),
        signs_with_ml_dsa_65: matches!(wire.public_key, WirePublicKey::MlDsa65(_)),
        nonce: wire.nonce,
        receiver_id: wire.receiver_id.clone(),
        block_hash: String::new(),
        max_block_height: Some(wire.max_block_height),
        hash: NearPayloadKind::DelegateAction
            .hash(&delegate_action)
            .to_vec(),
        actions: wire.actions.iter().map(NearAction::from).collect(),
    })
}

/// Decode a borsh NEP-413 `Payload`. Refuses trailing bytes.
#[flutter_rust_bridge::frb(sync)]
pub fn decode_near_message(payload: Vec<u8>) -> Result<NearMessage, String> {
    let wire = decode_wire_message(&payload)?;
    Ok(NearMessage {
        message: wire.message,
        nonce: wire.nonce.to_vec(),
        recipient: wire.recipient,
        callback_url: wire.callback_url,
        hash: NearPayloadKind::Message.hash(&payload).to_vec(),
    })
}

/// SHA-256 of the transaction bytes: the message NEAR signs and verifies.
#[flutter_rust_bridge::frb(sync)]
pub fn near_transaction_hash(transaction: Vec<u8>) -> Vec<u8> {
    Sha256::digest(&transaction).to_vec()
}

pub(crate) const ML_DSA_65_ONLY: &str =
    "NEAR accepts ML-DSA-65 keys only; this account is ML-DSA-87";

fn require_ml_dsa_65_key(public_key: &[u8]) -> Result<(), String> {
    if public_key.len() != ML_DSA_65_PUBLIC_KEY_LEN {
        return Err(ML_DSA_65_ONLY.to_string());
    }
    Ok(())
}

/// Sign a borsh `TransactionV0` for NEAR. Refuses unless `keypair` is
/// ML-DSA-65 *and* is the key the transaction declares. Returns
/// `signature ‖ public_key` (3309 + 1952 bytes).
#[flutter_rust_bridge::frb(sync)]
pub fn sign_near_transaction(
    keypair: &Keypair,
    transaction: Vec<u8>,
    entropy: Option<[u8; 32]>,
) -> Result<Vec<u8>, String> {
    sign_near_payload(keypair, NearPayloadKind::Transaction, transaction, entropy)
}

/// Sign what `kind` says `payload` is, for NEAR. Refuses unless `payload`
/// decodes as that, `keypair` is ML-DSA-65, *and* is the key a transaction
/// or delegate action declares. Returns `signature ‖ public_key`
/// (3309 + 1952 bytes).
#[flutter_rust_bridge::frb(sync)]
pub fn sign_near_payload(
    keypair: &Keypair,
    kind: NearPayloadKind,
    payload: Vec<u8>,
    entropy: Option<[u8; 32]>,
) -> Result<Vec<u8>, String> {
    if keypair.scheme != DilithiumScheme::MlDsa65 {
        return Err(ML_DSA_65_ONLY.to_string());
    }
    let secret = ml_dsa_65::SecretKey::from_bytes(&keypair.secret_key)
        .map_err(|e| format!("Secret key does not parse: {e:?}"))?;
    sign_declared(kind, &secret, &keypair.public_key, &payload, entropy)
}

/// `signature ‖ public_key` over `payload`, refused unless it decodes as
/// `kind` and, where that names the key that signs it, names `public_key`.
pub(crate) fn sign_declared(
    kind: NearPayloadKind,
    secret: &ml_dsa_65::SecretKey,
    public_key: &[u8],
    payload: &[u8],
    entropy: Option<[u8; 32]>,
) -> Result<Vec<u8>, String> {
    if let Some(declared) = declared_key(kind, payload)? {
        if declared.bytes() != public_key {
            return Err(format!(
                "{} is signed by {}, not by this account",
                kind.noun(),
                declared.text()
            ));
        }
    }

    let mut entropy = entropy;
    let hedge = entropy.as_mut().map(SensitiveBytes32::new);
    let hash = kind.hash(payload);
    // Pure ML-DSA, no context: NEAR's verifier passes none.
    let signature = secret
        .sign(&hash, None, hedge.as_ref())
        .map_err(|e| format!("Signing failed: {e:?}"))?;

    let mut response = Vec::with_capacity(ML_DSA_65_SIGNATURE_LEN + ML_DSA_65_PUBLIC_KEY_LEN);
    response.extend_from_slice(signature.as_ref());
    response.extend_from_slice(public_key);
    Ok(response)
}

/// Whether `signature` is a valid pure ML-DSA-65 signature by `public_key`
/// over the transaction, as the NEAR runtime checks it.
#[flutter_rust_bridge::frb(sync)]
pub fn verify_near_signature(
    public_key: Vec<u8>,
    transaction: Vec<u8>,
    signature: Vec<u8>,
) -> bool {
    let Ok(public) = ml_dsa_65::PublicKey::from_bytes(&public_key) else {
        return false;
    };
    public.verify(&Sha256::digest(&transaction), &signature, None)
}

/// The account's key in NEAR text form, `ml-dsa-65:<base58>`. This is the
/// `--signer-public-key` near-cli-rs takes and what an `AddKey` carries.
#[flutter_rust_bridge::frb(sync)]
pub fn near_public_key_text(public_key: Vec<u8>) -> Result<String, String> {
    require_ml_dsa_65_key(&public_key)?;
    Ok(format!(
        "ml-dsa-65:{}",
        bs58::encode(&public_key).into_string()
    ))
}

/// The on-chain handle of the key, `ml-dsa-65-hash:<base58>`: what
/// `view_access_key_list` shows, SHA3-256 of a domain tag and the key.
#[flutter_rust_bridge::frb(sync)]
pub fn near_public_key_handle(public_key: Vec<u8>) -> Result<String, String> {
    Ok(format!(
        "ml-dsa-65-hash:{}",
        bs58::encode(ml_dsa_65_handle(&public_key)?).into_string()
    ))
}

fn ml_dsa_65_handle(public_key: &[u8]) -> Result<[u8; 32], String> {
    require_ml_dsa_65_key(public_key)?;
    let mut hasher = Sha3_256::new();
    hasher.update(ML_DSA_65_HANDLE_DOMAIN_TAG);
    hasher.update(public_key);
    Ok(hasher.finalize().into())
}

/// The account the key stands for on its own: the NEP-655 universal account
/// (`0u…`) that starts with this key and nothing else. A computer derives the
/// same id from the key it is shown.
#[flutter_rust_bridge::frb(sync)]
pub fn near_universal_account_id(public_key: Vec<u8>) -> Result<String, String> {
    let handle = ml_dsa_65_handle(&public_key)?;
    let state_init = [
        KEY_ONLY_STATE_INIT_PREFIX.as_slice(),
        &[ML_DSA_65_HANDLE_TAG],
        &handle,
    ]
    .concat();
    Ok(universal_account_id(&state_init))
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::api::crypto::generate_keypair_from_seed;

    /// near-cli-rs 0.30.1 `sign-later` output for a 1 NEAR transfer
    /// alice.testnet → bob.testnet, ed25519 key 0x11×32, nonce 42, block hash
    /// 0x22×32. The same vector pins quantus-cli's encoder.
    const NEAR_CLI_UNSIGNED_B64: &str = "DQAAAGFsaWNlLnRlc3RuZXQAEREREREREREREREREREREREREREREREREREREREREREqAAAAAAAAAAsAAABib2IudGVzdG5ldCIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiAQAAAAMAAACh7czOG8LTAAAAAAAA";
    const NEAR_CLI_HASH_HEX: &str =
        "be358ec90e89b70256db586f72c4a280daa1199ba6f91398e9d034b72a7a6c9f";

    fn b64(s: &str) -> Vec<u8> {
        // Minimal base64 decoder: keeps the test free of a new dependency.
        const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = Vec::new();
        let mut buf = 0u32;
        let mut bits = 0;
        for &c in s.as_bytes() {
            if c == b'=' {
                break;
            }
            let v = ALPHABET.iter().position(|&a| a == c).expect("base64 char") as u32;
            buf = (buf << 6) | v;
            bits += 6;
            if bits >= 8 {
                bits -= 8;
                out.push((buf >> bits) as u8);
                buf &= (1 << bits) - 1;
            }
        }
        out
    }

    fn ml_dsa_65_keypair(seed: u8) -> Keypair {
        let mut seed = [seed; 32];
        let mut entropy = SensitiveBytes32::new(&mut seed);
        let keypair = ml_dsa_65::Keypair::generate(&mut entropy);
        Keypair {
            public_key: keypair.public().to_bytes().to_vec(),
            secret_key: keypair.secret().to_bytes().to_vec(),
            scheme: DilithiumScheme::MlDsa65,
        }
    }

    pub(crate) fn tx_for(keypair: &Keypair) -> Vec<u8> {
        let key: [u8; ML_DSA_65_PUBLIC_KEY_LEN] = keypair.public_key.as_slice().try_into().unwrap();
        borsh::to_vec(&WireTransaction {
            signer_id: "vault.alice.near".to_string(),
            public_key: WirePublicKey::MlDsa65(Box::new(key)),
            nonce: 101,
            receiver_id: "v2.ref-finance.near".to_string(),
            block_hash: [0x22; 32],
            actions: vec![WireAction::FunctionCall {
                method_name: "storage_deposit".to_string(),
                args: br#"{"registration_only":true}"#.to_vec(),
                gas: 30_000_000_000_000,
                deposit: 125 * 10u128.pow(21),
            }],
        })
        .unwrap()
    }

    #[test]
    fn decodes_near_cli_sign_later_output() {
        let bytes = b64(NEAR_CLI_UNSIGNED_B64);
        let tx = decode_near_transaction(bytes.clone()).unwrap();
        assert_eq!(tx.signer_id, "alice.testnet");
        assert_eq!(tx.receiver_id, "bob.testnet");
        assert_eq!(tx.nonce, 42);
        assert_eq!(
            tx.public_key,
            "ed25519:29d2S7vB453rNYFdR5Ycwt7y9haRT5fwVwL9zTmBhfV2"
        );
        assert_eq!(tx.public_key_bytes, vec![0x11; 32]);
        assert!(!tx.signs_with_ml_dsa_65);
        assert_eq!(
            tx.block_hash,
            "3JF3sEqM796hk5WFqA6EtmEwJQ9quALszsfJyvXNQKy3"
        );
        assert_eq!(hex::encode(&tx.hash), NEAR_CLI_HASH_HEX);
        assert_eq!(
            tx.actions,
            vec![NearAction {
                kind: NearActionKind::Transfer,
                amount: Some(10u128.pow(24)),
                ..Default::default()
            }]
        );
        assert_eq!(near_transaction_hash(bytes), tx.hash);
    }

    #[test]
    fn rejects_account_ids_the_chain_would_refuse() {
        for good in ["alice.testnet", "a1", "sub.a-b_c.near", &"a".repeat(64)] {
            assert!(check_account_id("t", good).is_ok(), "{good}");
        }
        for bad in [
            "a",
            "Alice.testnet",
            "alice..testnet",
            ".alice",
            "alice.",
            "-alice",
            "alice-",
            "ali--ce",
            "ali_-ce",
            "alice\u{202E}testnet",
            "alice testnet",
            &"a".repeat(65),
        ] {
            assert!(check_account_id("t", bad).is_err(), "{bad:?}");
        }

        let mut bytes = b64(NEAR_CLI_UNSIGNED_B64);
        // Flip the first byte of "alice.testnet" to an uppercase 'A'.
        bytes[4] = b'A';
        let err = decode_near_transaction(bytes).unwrap_err();
        assert!(err.contains("signer"), "{err}");
    }

    #[test]
    fn rejects_trailing_and_truncated_bytes() {
        let bytes = b64(NEAR_CLI_UNSIGNED_B64);
        let mut extended = bytes.clone();
        extended.push(0);
        assert!(decode_near_transaction(extended).is_err());
        assert!(decode_near_transaction(bytes[..bytes.len() - 1].to_vec()).is_err());
        assert!(decode_near_transaction(Vec::new()).is_err());
    }

    #[test]
    fn decodes_every_action_kind() {
        let key = WirePublicKey::MlDsa65(Box::new([0x33; ML_DSA_65_PUBLIC_KEY_LEN]));
        let ed = WirePublicKey::Ed25519([0x11; 32]);
        let bytes = borsh::to_vec(&WireTransaction {
            signer_id: "a.near".to_string(),
            public_key: key.clone(),
            nonce: 1,
            receiver_id: "b.near".to_string(),
            block_hash: [0; 32],
            actions: vec![
                WireAction::CreateAccount,
                WireAction::DeployContract { code: vec![0; 10] },
                WireAction::Transfer { deposit: 5 },
                WireAction::Stake {
                    stake: 7,
                    public_key: ed.clone(),
                },
                WireAction::AddKey {
                    public_key: key.clone(),
                    access_key: WireAccessKey {
                        nonce: 0,
                        permission: WireAccessKeyPermission::FullAccess,
                    },
                },
                WireAction::AddKey {
                    public_key: ed.clone(),
                    access_key: WireAccessKey {
                        nonce: 0,
                        permission: WireAccessKeyPermission::FunctionCall(
                            WireFunctionCallPermission {
                                allowance: Some(250),
                                receiver_id: "c.near".to_string(),
                                method_names: vec!["ping".to_string()],
                            },
                        ),
                    },
                },
                WireAction::DeleteKey {
                    public_key: ed.clone(),
                },
                WireAction::DeleteAccount {
                    beneficiary_id: "d.near".to_string(),
                },
            ],
        })
        .unwrap();

        let tx = decode_near_transaction(bytes).unwrap();
        assert!(tx.signs_with_ml_dsa_65);
        assert!(tx.public_key.starts_with("ml-dsa-65:"));
        assert_eq!(tx.actions.len(), 8);
        let kinds: Vec<NearActionKind> = tx.actions.iter().map(|a| a.kind).collect();
        assert_eq!(
            kinds,
            vec![
                NearActionKind::CreateAccount,
                NearActionKind::DeployContract,
                NearActionKind::Transfer,
                NearActionKind::Stake,
                NearActionKind::AddKey,
                NearActionKind::AddKey,
                NearActionKind::DeleteKey,
                NearActionKind::DeleteAccount,
            ]
        );
        assert_eq!(tx.actions[1].code_len, Some(10));
        assert_eq!(
            tx.actions[1].code_hash.as_deref(),
            Some(Sha256::digest([0u8; 10]).as_slice())
        );
        assert_eq!(tx.actions[2].amount, Some(5));
        assert_eq!(
            (tx.actions[3].amount, tx.actions[3].public_key.as_deref()),
            (Some(7), Some(ed.text().as_str()))
        );
        assert_eq!(
            tx.actions[4],
            NearAction {
                kind: NearActionKind::AddKey,
                public_key: Some(key.text()),
                full_access: true,
                ..Default::default()
            }
        );
        assert_eq!(
            tx.actions[5],
            NearAction {
                kind: NearActionKind::AddKey,
                public_key: Some(ed.text()),
                full_access: false,
                target: Some("c.near".to_string()),
                amount: Some(250),
                method_names: vec!["ping".to_string()],
                ..Default::default()
            }
        );
        assert_eq!(tx.actions[6].public_key, Some(ed.text()));
        assert_eq!(tx.actions[7].target, Some("d.near".to_string()));
    }

    #[test]
    fn function_call_action_carries_method_args_gas_and_deposit() {
        let keypair = ml_dsa_65_keypair(7);
        let tx = decode_near_transaction(tx_for(&keypair)).unwrap();
        assert_eq!(tx.signer_id, "vault.alice.near");
        assert_eq!(tx.receiver_id, "v2.ref-finance.near");
        assert_eq!(tx.public_key_bytes, keypair.public_key);
        assert!(tx.signs_with_ml_dsa_65);
        assert_eq!(
            tx.actions,
            vec![NearAction {
                kind: NearActionKind::FunctionCall,
                target: Some("storage_deposit".to_string()),
                args: Some(br#"{"registration_only":true}"#.to_vec()),
                gas: Some(30_000_000_000_000),
                amount: Some(125 * 10u128.pow(21)),
                ..Default::default()
            }]
        );
    }

    #[test]
    fn signs_pure_ml_dsa_65_over_the_hash_and_appends_the_key() {
        let keypair = ml_dsa_65_keypair(7);
        let tx = tx_for(&keypair);

        let response = sign_near_transaction(&keypair, tx.clone(), Some([9; 32])).unwrap();
        assert_eq!(
            response.len(),
            ML_DSA_65_SIGNATURE_LEN + ML_DSA_65_PUBLIC_KEY_LEN
        );
        let (signature, public) = response.split_at(ML_DSA_65_SIGNATURE_LEN);
        assert_eq!(public, keypair.public_key.as_slice());

        assert!(verify_near_signature(
            public.to_vec(),
            tx.clone(),
            signature.to_vec()
        ));

        // Pure signature: verifies with no context and fails under the
        // Quantus extrinsic context.
        let verifier = ml_dsa_65::PublicKey::from_bytes(public).unwrap();
        let hash = Sha256::digest(&tx);
        assert!(verifier.verify(&hash, signature, None));
        assert!(!verifier.verify(&hash, signature, Some(crate::signing_context::EXTRINSIC)));

        // Bound to this exact transaction.
        let mut other = tx.clone();
        let nonce_offset = 4 + "vault.alice.near".len() + 1 + ML_DSA_65_PUBLIC_KEY_LEN;
        other[nonce_offset] ^= 1;
        assert!(!verify_near_signature(
            public.to_vec(),
            other,
            signature.to_vec()
        ));

        // Deterministic signing (no hedge) is also accepted.
        let det = sign_near_transaction(&keypair, tx.clone(), None).unwrap();
        assert!(verify_near_signature(
            keypair.public_key.clone(),
            tx,
            det[..ML_DSA_65_SIGNATURE_LEN].to_vec()
        ));
    }

    #[test]
    fn refuses_other_keys_and_ml_dsa_87_accounts() {
        let keypair = ml_dsa_65_keypair(7);
        let other = ml_dsa_65_keypair(8);
        let tx = tx_for(&keypair);

        let err = sign_near_transaction(&other, tx.clone(), None).unwrap_err();
        assert!(err.contains("not by this account"), "{err}");

        let ml87 = generate_keypair_from_seed(vec![1; 32]);
        assert_eq!(ml87.scheme, DilithiumScheme::MlDsa87);
        let err = sign_near_transaction(&ml87, tx, None).unwrap_err();
        assert!(err.contains("ML-DSA-65"), "{err}");
        assert!(near_public_key_text(ml87.public_key.clone()).is_err());
        assert!(near_public_key_handle(ml87.public_key).is_err());
    }

    #[test]
    fn key_text_and_handle_match_nearcore() {
        let mut keypair = ml_dsa_65_keypair(7);
        keypair.public_key = vec![0x42; ML_DSA_65_PUBLIC_KEY_LEN];

        let text = near_public_key_text(keypair.public_key.clone()).unwrap();
        assert!(text.starts_with("ml-dsa-65:"));
        assert_eq!(
            bs58::decode(&text["ml-dsa-65:".len()..])
                .into_vec()
                .unwrap(),
            keypair.public_key
        );

        // Golden from quantus-cli (SHA3-256 over tag ‖ key), cross-checked
        // against near-cli-rs's "pub key hash" display.
        let handle = near_public_key_handle(keypair.public_key.clone()).unwrap();
        let handle_bytes = bs58::decode(&handle["ml-dsa-65-hash:".len()..])
            .into_vec()
            .unwrap();
        assert_eq!(
            hex::encode(handle_bytes),
            "0ef8ccba4bb1a8859f1cc3d17c4d9d35712b8ddedd3875906559c50f7dd86505"
        );
    }

    /// NEAR Signer's fixtures (near-signer-iOS `Tests/.../Fixtures.swift`),
    /// produced by near-api-js 7.3.1: name, borsh, base58 of what is signed.
    const NEAR_API_JS_TRANSACTIONS: [(&str, &str, &str); 14] = [
        (
            "transfer",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAAsAAABib2IudGVzdG5ldDlKvrNecHYJ3o9ztj1DvRo3b/5nk1yqaJN90pvATmc8AQAAAAMAAIBxZDO2KaM9AQAAAAAA",
            "Dt14S8X7ZntGvTjsmRmjQ6ZEbGFoqcZVxGpGqi1ikBAq",
        ),
        (
            "createAccount",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAABEAAABzdWIuYWxpY2UudGVzdG5ldDlKvrNecHYJ3o9ztj1DvRo3b/5nk1yqaJN90pvATmc8AwAAAAADAACA9krhxwItFQAAAAAAAAUAO5OwMlO5cVIT7DFOtQ7MmdJWAsy1sFn5H1HSRxDVQyYAAAAAAAAAAAE=",
            "6eTPxcFr2JsxvS4pgeKL86ZZGKmWcT2PiDY165NdzEgd",
        ),
        (
            "functionCall",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAAwAAAB1c2RjLnRlc3RuZXQ5Sr6zXnB2Cd6Pc7Y9Q70aN2/+Z5NcqmiTfdKbwE5nPAEAAAACCwAAAGZ0X3RyYW5zZmVyMAAAAHsicmVjZWl2ZXJfaWQiOiJib2IudGVzdG5ldCIsImFtb3VudCI6IjEwMDAwMDAifQDgV+tIGwAAAQAAAAAAAAAAAAAAAAAAAA==",
            "7koV91cg2DceMaTp95XEKYfQ6iKmhxoBN6JLpuweVYJp",
        ),
        (
            "functionCallBinary",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAABAAAABjb250cmFjdC50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAAAgMAAAByYXcEAAAAAQID/wDAbjHZEAEAAAAAAAAAAAAAAAAAAAAAAA==",
            "9M6zDpiZZqgDAQv8gXGGjqVPvrp6sQgKV5rkfQftPz7N",
        ),
        (
            "deployContract",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAAAQgAAAAAYXNtAQAAAA==",
            "27EhcFrRCYSQt2NGcx2VpQhxSXEWuqgQ6LSz89Jqm9RN",
        ),
        (
            "stake",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAABAAAAGr8nu2P2L0iAAAAAAAAO5OwMlO5cVIT7DFOtQ7MmdJWAsy1sFn5H1HSRxDVQyY=",
            "9CnuLZpNDzYUVDhUJs76GUMhLF8W21E5ehhTYsdT7BeH",
        ),
        (
            "addFunctionCallKey",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAABQA7k7AyU7lxUhPsMU61DsyZ0lYCzLWwWfkfUdJHENVDJgAAAAAAAAAAAAEAAEBoO7PzhvA0AAAAAAAACwAAAGFwcC50ZXN0bmV0AgAAAAEAAABhAQAAAGI=",
            "5dtXUKDh7e95wW5AumozuFXgoAmbgaWek635vK7nD99W",
        ),
        (
            "addFunctionCallKeyNoAllowance",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAABQA7k7AyU7lxUhPsMU61DsyZ0lYCzLWwWfkfUdJHENVDJgAAAAAAAAAAAAALAAAAYXBwLnRlc3RuZXQAAAAA",
            "FpTQxr9LFfwEEJfNnJBd2uv5v8w7yg81PdB7DtwS8Ggf",
        ),
        (
            "deleteKey",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAABgDFceM+LjbCxyjWF+p3qI4jIMhpfqyLRjrfwBKLloJcvw==",
            "EzxyCRQn1cVHQmfqZ6LAcQcyNusUMqFYYFrxkYCHcHq7",
        ),
        (
            "deleteAccount",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAABwsAAABib2IudGVzdG5ldA==",
            "Bj7bRDEYqkiB6yJ1icUx2HExJefnaQiQMDKrHnw4sELL",
        ),
        (
            "deployGlobalByHash",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAACQgAAAAAYXNtAQAAAAA=",
            "B8zL7B4pvUgQQEBpNKXXCmcFfb2hKdkjeTMwfUsL5nYa",
        ),
        (
            "deployGlobalByAccount",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAACQgAAAAAYXNtAQAAAAE=",
            "GrVN93vH4nW4j7uS4TXTMdsfhEbn8auUKZpmHvZRxeV5",
        ),
        (
            "useGlobalByAccount",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAACgEOAAAAZ2xvYmFsLnRlc3RuZXQ=",
            "8pUR2bhTsi6UGJ3JNGcNFQBLhkzE4ZcbseLxsnv6HxYY",
        ),
        (
            "useGlobalByHash",
            "DQAAAGFsaWNlLnRlc3RuZXQAxXHjPi42wsco1hfqd6iOIyDIaX6si0Y638ASi5aCXL8HAAAAAAAAAA0AAABhbGljZS50ZXN0bmV0OUq+s15wdgnej3O2PUO9Gjdv/meTXKpok33Sm8BOZzwBAAAACgAHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBw==",
            "6xCeB6FQK1wyMUX5rXd9e49jBziKh4fipc3fsLuNH2d5",
        ),
    ];
    /// The NEP-366 tag and `borsh(DelegateAction)`: alice.testnet has
    /// app.testnet receive 5 yoctoNEAR and a `ping` call, nonce 9, up to
    /// block 1000.
    const NEAR_API_JS_DELEGATE_B64: &str = "bgEAQA0AAABhbGljZS50ZXN0bmV0CwAAAGFwcC50ZXN0bmV0AgAAAAMFAAAAAAAAAAAAAAAAAAAAAgQAAABwaW5nAgAAAHt9AKByThgJAAAAAAAAAAAAAAAAAAAAAAAACQAAAAAAAADoAwAAAAAAAADFceM+LjbCxyjWF+p3qI4jIMhpfqyLRjrfwBKLloJcvw==";
    const NEAR_API_JS_DELEGATE_HASH: &str = "9GDrVvJHGh8uPDTaYiUyQEHqKEv37iDaVHNdkaezaQ13";
    /// A relayer's transaction whose one action carries that delegate action,
    /// signed.
    const NEAR_API_JS_RELAY_B64: &str = "DwAAAHJlbGF5ZXIudGVzdG5ldAA7k7AyU7lxUhPsMU61DsyZ0lYCzLWwWfkfUdJHENVDJgMAAAAAAAAADQAAAGFsaWNlLnRlc3RuZXQ5Sr6zXnB2Cd6Pc7Y9Q70aN2/+Z5NcqmiTfdKbwE5nPAEAAAAIDQAAAGFsaWNlLnRlc3RuZXQLAAAAYXBwLnRlc3RuZXQCAAAAAwUAAAAAAAAAAAAAAAAAAAACBAAAAHBpbmcCAAAAe30AoHJOGAkAAAAAAAAAAAAAAAAAAAAAAAAJAAAAAAAAAOgDAAAAAAAAAMVx4z4uNsLHKNYX6neojiMgyGl+rItGOt/AEouWgly/ANftohdUh7N5vKnzZseUcapnvfdKs7USGSq8Eiiuc+cHNDpC5DKcq7FTQam21FEUqKsB4V3huL5TRSh2xvDBmws=";
    /// `borsh(Payload)` of NEP-413: "Login to app" for app.near, nonce
    /// 0x01×32, callback https://app.near/cb.
    const NEAR_API_JS_MESSAGE_B64: &str = "DAAAAExvZ2luIHRvIGFwcAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBCAAAAGFwcC5uZWFyARMAAABodHRwczovL2FwcC5uZWFyL2Ni";
    const NEAR_API_JS_MESSAGE_HASH: &str = "BfcnB2cxyP8wZCuVKxb2LosCTijeexZJxREwbYvdf6L5";

    fn base58(bytes: &[u8]) -> String {
        bs58::encode(bytes).into_string()
    }

    pub(crate) fn delegate_for(keypair: &Keypair) -> Vec<u8> {
        let key: [u8; ML_DSA_65_PUBLIC_KEY_LEN] = keypair.public_key.as_slice().try_into().unwrap();
        borsh::to_vec(&WireDelegateAction {
            sender_id: "vault.alice.near".to_string(),
            receiver_id: "usdc.near".to_string(),
            actions: vec![WireAction::FunctionCall {
                method_name: "ft_transfer".to_string(),
                args: br#"{"receiver_id":"bob.near","amount":"1000000"}"#.to_vec(),
                gas: 30_000_000_000_000,
                deposit: 1,
            }],
            nonce: 102,
            max_block_height: 150_000_900,
            public_key: WirePublicKey::MlDsa65(Box::new(key)),
        })
        .unwrap()
    }

    fn verifies(kind: NearPayloadKind, keypair: &Keypair, payload: &[u8], signed: &[u8]) -> bool {
        let (signature, public) = signed.split_at(ML_DSA_65_SIGNATURE_LEN);
        public == keypair.public_key.as_slice()
            && ml_dsa_65::PublicKey::from_bytes(public).unwrap().verify(
                &kind.hash(payload),
                signature,
                None,
            )
    }

    #[test]
    fn hashes_and_decodes_the_near_api_js_transactions() {
        for (name, borsh, hash) in NEAR_API_JS_TRANSACTIONS {
            let bytes = b64(borsh);
            assert_eq!(
                base58(&near_transaction_hash(bytes.clone())),
                hash,
                "{name}"
            );
            let decoded = decode_near_transaction(bytes);
            // Global contract actions (tags 9 and 10) are not reviewed here yet,
            // so a transaction that carries one is refused, never half shown.
            if name.contains("Global") {
                assert!(decoded.is_err(), "{name}");
                continue;
            }
            let tx = decoded.unwrap_or_else(|error| panic!("{name}: {error}"));
            assert_eq!(base58(&tx.hash), hash, "{name}");
            assert_eq!(tx.signer_id, "alice.testnet", "{name}");
            assert_eq!(tx.nonce, 7, "{name}");
            assert_eq!(tx.max_block_height, None, "{name}");
            assert_eq!(
                tx.public_key, "ed25519:EHk3HArKPRpX7564aTMD7VJdbQRoWA9JvJaEvbta2iSz",
                "{name}"
            );
        }
    }

    #[test]
    fn tags_a_delegate_action_and_a_message_before_hashing() {
        assert_eq!(
            NearPayloadKind::DelegateAction.hash(&[9, 9]),
            <[u8; 32]>::from(Sha256::digest([0x6e, 0x01, 0x00, 0x40, 9, 9]))
        );
        assert_eq!(
            NearPayloadKind::Message.hash(&[9, 9]),
            <[u8; 32]>::from(Sha256::digest([0x9d, 0x01, 0x00, 0x80, 9, 9]))
        );
        assert_eq!(
            NearPayloadKind::Transaction.hash(&[9, 9]),
            <[u8; 32]>::from(Sha256::digest([9, 9]))
        );
    }

    #[test]
    fn decodes_the_near_api_js_delegate_action() {
        let prefixed = b64(NEAR_API_JS_DELEGATE_B64);
        let (tag, bytes) = prefixed.split_at(4);
        assert_eq!(tag, [0x6e, 0x01, 0x00, 0x40]);

        let delegate = decode_near_delegate_action(bytes.to_vec()).unwrap();
        assert_eq!(base58(&delegate.hash), NEAR_API_JS_DELEGATE_HASH);
        assert_eq!(delegate.signer_id, "alice.testnet");
        assert_eq!(delegate.receiver_id, "app.testnet");
        assert_eq!(delegate.nonce, 9);
        assert_eq!(delegate.max_block_height, Some(1000));
        assert_eq!(delegate.block_hash, "");
        assert_eq!(
            delegate.public_key,
            "ed25519:EHk3HArKPRpX7564aTMD7VJdbQRoWA9JvJaEvbta2iSz"
        );
        assert!(!delegate.signs_with_ml_dsa_65);
        assert_eq!(
            delegate.actions,
            vec![
                NearAction {
                    kind: NearActionKind::Transfer,
                    amount: Some(5),
                    ..Default::default()
                },
                NearAction {
                    kind: NearActionKind::FunctionCall,
                    target: Some("ping".to_string()),
                    args: Some(b"{}".to_vec()),
                    gas: Some(10_000_000_000_000),
                    amount: Some(0),
                    ..Default::default()
                },
            ]
        );

        let mut extended = bytes.to_vec();
        extended.push(0);
        assert!(decode_near_delegate_action(extended).is_err());
        assert!(decode_near_delegate_action(bytes[..bytes.len() - 1].to_vec()).is_err());
        // The tag is hashed, never part of what decodes.
        assert!(decode_near_delegate_action(prefixed.clone()).is_err());
        // Neither kind reads as the other.
        assert!(decode_near_transaction(bytes.to_vec()).is_err());
        assert!(decode_near_message(bytes.to_vec()).is_err());
        assert!(decode_near_delegate_action(b64(NEAR_API_JS_TRANSACTIONS[0].1)).is_err());
    }

    #[test]
    fn refuses_a_delegate_action_inside_anything() {
        // The relayer's transaction: its action has tag 8, a signed delegate
        // action, which this device does not review.
        assert!(decode_near_transaction(b64(NEAR_API_JS_RELAY_B64)).is_err());

        let keypair = ml_dsa_65_keypair(7);
        let mut nested = delegate_for(&keypair);
        // The one action's tag follows the two account ids and the count.
        let tag = 4 + "vault.alice.near".len() + 4 + "usdc.near".len() + 4;
        assert_eq!(nested[tag], 2);
        nested[tag] = 8;
        assert!(decode_near_delegate_action(nested).is_err());
    }

    #[test]
    fn decodes_the_near_api_js_message() {
        let bytes = b64(NEAR_API_JS_MESSAGE_B64);
        let message = decode_near_message(bytes.clone()).unwrap();
        assert_eq!(base58(&message.hash), NEAR_API_JS_MESSAGE_HASH);
        assert_eq!(message.message, "Login to app");
        assert_eq!(message.nonce, vec![1; 32]);
        assert_eq!(message.recipient, "app.near");
        assert_eq!(message.callback_url.as_deref(), Some("https://app.near/cb"));

        let mut extended = bytes.clone();
        extended.push(0);
        assert!(decode_near_message(extended).is_err());
        assert!(decode_near_message(bytes[..bytes.len() - 1].to_vec()).is_err());
        assert!(decode_near_message(Vec::new()).is_err());
        // The option byte is 0 or 1.
        let mut bad_option = bytes.clone();
        let option = bytes.len() - 4 - "https://app.near/cb".len() - 1;
        assert_eq!(bad_option[option], 1);
        bad_option[option] = 2;
        assert!(decode_near_message(bad_option).is_err());
        // Not valid UTF-8.
        let mut bad_text = bytes;
        bad_text[4] = 0xFF;
        assert!(decode_near_message(bad_text).is_err());
    }

    #[test]
    fn signs_a_delegate_action_under_the_nep_366_tag() {
        let keypair = ml_dsa_65_keypair(7);
        let delegate = delegate_for(&keypair);
        let kind = NearPayloadKind::DelegateAction;

        let decoded = decode_near_delegate_action(delegate.clone()).unwrap();
        assert!(decoded.signs_with_ml_dsa_65);
        assert_eq!(decoded.public_key_bytes, keypair.public_key);
        assert_eq!(decoded.max_block_height, Some(150_000_900));

        let signed = sign_near_payload(&keypair, kind, delegate.clone(), Some([9; 32])).unwrap();
        assert_eq!(
            signed.len(),
            ML_DSA_65_SIGNATURE_LEN + ML_DSA_65_PUBLIC_KEY_LEN
        );
        assert!(verifies(kind, &keypair, &delegate, &signed));
        // Not a signature over the bare bytes, so never a transaction's.
        assert!(!verifies(
            NearPayloadKind::Transaction,
            &keypair,
            &delegate,
            &signed
        ));
        assert!(!verifies(
            NearPayloadKind::Message,
            &keypair,
            &delegate,
            &signed
        ));

        let other = ml_dsa_65_keypair(8);
        let err = sign_near_payload(&other, kind, delegate.clone(), None).unwrap_err();
        assert!(err.contains("not by this account"), "{err}");
        let ml87 = generate_keypair_from_seed(vec![1; 32]);
        let err = sign_near_payload(&ml87, kind, delegate.clone(), None).unwrap_err();
        assert!(err.contains("ML-DSA-65"), "{err}");

        // Signed only as what it decodes as.
        assert!(sign_near_payload(
            &keypair,
            NearPayloadKind::Transaction,
            delegate.clone(),
            None
        )
        .is_err());
        assert!(sign_near_payload(&keypair, NearPayloadKind::Message, delegate, None).is_err());
        assert!(sign_near_payload(&keypair, kind, tx_for(&keypair), None).is_err());
    }

    #[test]
    fn signs_a_message_under_the_nep_413_tag() {
        let keypair = ml_dsa_65_keypair(7);
        let message = b64(NEAR_API_JS_MESSAGE_B64);
        let kind = NearPayloadKind::Message;

        let signed = sign_near_payload(&keypair, kind, message.clone(), Some([9; 32])).unwrap();
        assert!(verifies(kind, &keypair, &message, &signed));
        assert!(!verifies(
            NearPayloadKind::Transaction,
            &keypair,
            &message,
            &signed
        ));
        assert!(!verifies(
            NearPayloadKind::DelegateAction,
            &keypair,
            &message,
            &signed
        ));

        // A message names no key, so any ML-DSA-65 account may sign it.
        let other = ml_dsa_65_keypair(8);
        let by_other = sign_near_payload(&other, kind, message.clone(), None).unwrap();
        assert!(verifies(kind, &other, &message, &by_other));
        let ml87 = generate_keypair_from_seed(vec![1; 32]);
        assert!(sign_near_payload(&ml87, kind, message.clone(), None).is_err());

        // A transaction is never signed as a message, nor a message as one.
        assert!(sign_near_payload(&keypair, kind, tx_for(&keypair), None).is_err());
        assert!(sign_near_payload(&keypair, NearPayloadKind::Transaction, message, None).is_err());
    }

    #[test]
    fn signs_a_transaction_the_same_through_either_entry() {
        let keypair = ml_dsa_65_keypair(7);
        let tx = tx_for(&keypair);
        assert_eq!(
            sign_near_payload(&keypair, NearPayloadKind::Transaction, tx.clone(), None).unwrap(),
            sign_near_transaction(&keypair, tx, None).unwrap()
        );
    }

    /// A field of NEAR Signer's ML-DSA-65 vector, made with near-api-js 7.3.1
    /// (https://github.com/near/near-signer-iOS,
    /// host/rust/near-signer-qr/tests/ml-dsa-65-vector.json, MIT licence).
    fn near_signer_vector(name: &str) -> String {
        let text = include_str!("testdata/near_signer_ml_dsa_65_vector.json");
        let key = format!("\"{name}\": \"");
        let start = text.find(&key).expect("a field of the vector") + key.len();
        let end = text[start..].find('"').expect("the closing quote");
        text[start..start + end].to_string()
    }

    #[test]
    fn agrees_with_near_api_js_on_an_ml_dsa_65_key_signature_and_account() {
        let key_text = near_signer_vector("publicKey");
        let key = bs58::decode(key_text.strip_prefix("ml-dsa-65:").unwrap())
            .into_vec()
            .unwrap();
        let transaction = b64(&near_signer_vector("transaction"));
        let signature = b64(&near_signer_vector("signature"));

        let decoded = decode_near_transaction(transaction.clone()).unwrap();
        assert_eq!(decoded.signer_id, "alice.testnet");
        assert_eq!(decoded.public_key, key_text);
        assert!(decoded.signs_with_ml_dsa_65);
        assert_eq!(
            bs58::encode(&decoded.hash).into_string(),
            near_signer_vector("digest")
        );

        assert!(verify_near_signature(
            key.clone(),
            transaction.clone(),
            signature.clone()
        ));
        let mut tampered = signature;
        tampered[100] ^= 1;
        assert!(!verify_near_signature(key.clone(), transaction, tampered));

        assert_eq!(
            near_public_key_handle(key.clone()).unwrap(),
            near_signer_vector("handle")
        );
        assert_eq!(
            near_universal_account_id(key).unwrap(),
            near_signer_vector("accountId")
        );
    }

    /// NEAR Signer's pattern key (byte i is i mod 251), checked there against
    /// nearcore's vectors.
    #[test]
    fn derives_the_universal_account_of_a_key() {
        let key: Vec<u8> = (0..ML_DSA_65_PUBLIC_KEY_LEN)
            .map(|i| (i % 251) as u8)
            .collect();
        assert_eq!(
            hex::encode(ml_dsa_65_handle(&key).unwrap()),
            "a578162387b89691bebd78ddc237074b2ebbd7b3f08467ea7c33ceaad5b7bcde"
        );
        assert_eq!(
            near_universal_account_id(key).unwrap(),
            "0u5ywz5wh3sgdf205z3yw5x7fxb5bqessrs2d1431en7yz9w3r13g0"
        );
        assert!(near_universal_account_id(vec![1; 2592]).is_err());
    }

    fn key_only_state_init(keypair: &Keypair) -> Vec<u8> {
        [
            KEY_ONLY_STATE_INIT_PREFIX.as_slice(),
            &[ML_DSA_65_HANDLE_TAG],
            &ml_dsa_65_handle(&keypair.public_key).unwrap(),
        ]
        .concat()
    }

    fn activation_for(keypair: &Keypair, receiver_id: &str, raw_state_init: Vec<u8>) -> Vec<u8> {
        let key: [u8; ML_DSA_65_PUBLIC_KEY_LEN] = keypair.public_key.as_slice().try_into().unwrap();
        borsh::to_vec(&WireTransaction {
            signer_id: near_universal_account_id(keypair.public_key.clone()).unwrap(),
            public_key: WirePublicKey::MlDsa65(Box::new(key)),
            nonce: 1,
            receiver_id: receiver_id.to_string(),
            block_hash: [0x22; 32],
            actions: vec![WireAction::UniversalStateInit {
                raw_state_init,
                deposit: 0,
            }],
        })
        .unwrap()
    }

    #[test]
    fn decodes_and_signs_the_activation_of_a_universal_account() {
        let keypair = ml_dsa_65_keypair(7);
        let account = near_universal_account_id(keypair.public_key.clone()).unwrap();
        let state_init = key_only_state_init(&keypair);
        let activation = activation_for(&keypair, &account, state_init.clone());

        // Action tag 15, as nearcore numbers it.
        let tag_at = activation.len() - state_init.len() - 4 - 16 - 1;
        assert_eq!(activation[tag_at], 15);

        let tx = decode_near_transaction(activation.clone()).unwrap();
        assert_eq!(tx.signer_id, account);
        assert_eq!(tx.receiver_id, account);
        assert_eq!(
            tx.actions,
            vec![NearAction {
                kind: NearActionKind::UniversalStateInit,
                target: Some(account.clone()),
                public_key: Some(near_public_key_handle(keypair.public_key.clone()).unwrap()),
                amount: Some(0),
                ..Default::default()
            }]
        );
        let signed = sign_near_transaction(&keypair, activation.clone(), None).unwrap();
        assert!(verifies(
            NearPayloadKind::Transaction,
            &keypair,
            &activation,
            &signed
        ));
    }

    #[test]
    fn refuses_a_state_init_it_cannot_show_in_full() {
        let keypair = ml_dsa_65_keypair(7);
        let account = near_universal_account_id(keypair.public_key.clone()).unwrap();
        let state_init = key_only_state_init(&keypair);

        // The network creates the account the state init describes, never another.
        let other = near_universal_account_id(ml_dsa_65_keypair(8).public_key).unwrap();
        let error = decode_near_transaction(activation_for(&keypair, &other, state_init.clone()))
            .unwrap_err();
        assert_eq!(
            error,
            format!("The state init describes account {account}, not the receiver {other}")
        );

        // A contract (code hash), a storage entry, a second key, a trailing byte.
        let handle = &state_init[KEY_ONLY_STATE_INIT_PREFIX.len()..];
        let with_contract = [&[0, 1, 0][..], &[9; 32], &[0, 0, 0, 0, 1, 0, 0, 0], handle].concat();
        let with_storage = [
            &[0, 0, 1, 0, 0, 0][..],
            &[1, 0, 0, 0, 7, 1, 0, 0, 0, 8],
            &[1, 0, 0, 0],
            handle,
        ]
        .concat();
        let two_keys = [&[0, 0, 0, 0, 0, 0, 2, 0, 0, 0][..], handle, handle].concat();
        let trailing = [state_init.as_slice(), &[0]].concat();
        for raw in [with_contract, with_storage, two_keys, trailing, vec![]] {
            let receiver = universal_account_id(&raw);
            let error =
                decode_near_transaction(activation_for(&keypair, &receiver, raw)).unwrap_err();
            assert!(error.starts_with("Only a universal state init with one key"));
        }
    }

    #[test]
    fn an_account_activates_itself_only_with_the_key_that_signs() {
        let keypair = ml_dsa_65_keypair(7);
        let other = ml_dsa_65_keypair(8);
        let other_account = near_universal_account_id(other.public_key.clone()).unwrap();
        let other_handle = near_public_key_handle(other.public_key.clone()).unwrap();

        // Signed by `other`'s account id with `keypair`'s key: the network refuses it.
        let key: [u8; ML_DSA_65_PUBLIC_KEY_LEN] = keypair.public_key.as_slice().try_into().unwrap();
        let activation = |signer_id: &str| {
            borsh::to_vec(&WireTransaction {
                signer_id: signer_id.to_string(),
                public_key: WirePublicKey::MlDsa65(Box::new(key)),
                nonce: 1,
                receiver_id: other_account.clone(),
                block_hash: [0x22; 32],
                actions: vec![WireAction::UniversalStateInit {
                    raw_state_init: key_only_state_init(&other),
                    deposit: 0,
                }],
            })
            .unwrap()
        };
        assert_eq!(
            decode_near_transaction(activation(&other_account)).unwrap_err(),
            format!("The state init gives {other_account} the key {other_handle}, not the key that signs")
        );

        // Another account may create it for whoever holds the key.
        let tx = decode_near_transaction(activation("sponsor.near")).unwrap();
        assert_eq!(
            tx.actions[0].target.as_deref(),
            Some(other_account.as_str())
        );
        assert_eq!(
            tx.actions[0].public_key.as_deref(),
            Some(other_handle.as_str())
        );
    }
}
