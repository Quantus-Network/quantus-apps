//! The cold wallet's signing key, used inside Rust without handing signing
//! material to Dart.
//!
//! The recovery phrase is kept in [`crate::sealed_secret`]: the OS releases it
//! for one operation behind user presence and Rust wipes the phrase, seed, and
//! derived secret key before returning. None of these functions is `sync`, so
//! prompts never block the UI thread.

use crate::api::crypto::{address_of, dispatch, DilithiumScheme};
use crate::api::near::{sign_declared_transaction, ML_DSA_65_ONLY};
use crate::api::wormhole::{nullifier_hex_for_secret, prove_leaf_with_secret, ProofOutput};
use crate::sealed_secret::{self, Failure, Refusal, SensitiveVec};
use crate::signing_context;
use qp_rusty_crystals_hdwallet::{
    generate_wormhole_from_seed, mnemonic_to_seed, SensitiveBytes32, SensitiveBytes64,
};
use sp_core::crypto::{AccountId32, Ss58Codec};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};

const PHRASE_SLOT: &str = "cold_wallet_recovery_phrase";

static CANCEL_SEALED_WORMHOLE_PROVE: AtomicBool = AtomicBool::new(false);

pub struct WormholeNullifierTarget {
    pub path: String,
    pub expected_address: String,
    pub transfer_count: u64,
}

pub struct SealedWormholeProofInput {
    pub path: String,
    pub transfer_count: u64,
    pub wormhole_address: Vec<u8>,
    pub input_amount: u32,
    pub block_hash: Vec<u8>,
    pub block_number: u32,
    pub parent_hash: Vec<u8>,
    pub state_root: Vec<u8>,
    pub extrinsics_root: Vec<u8>,
    pub digest: Vec<u8>,
    pub zk_tree_root: Vec<u8>,
    pub sorted_siblings_flat: Vec<u8>,
    pub positions: Vec<u8>,
    pub exit_account_1: Vec<u8>,
    pub output_amount_1: u32,
    pub exit_account_2: Vec<u8>,
    pub output_amount_2: u32,
    pub volume_fee_bps: u32,
    pub asset_id: u32,
}

pub struct AccountPath {
    pub path: String,
    pub scheme: DilithiumScheme,
}

#[derive(Debug)]
pub struct AccountPublicKey {
    pub address: String,
    pub public_key: Vec<u8>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SealedKeyFailure {
    Cancelled,
    NotRecognised,
    Missing,
    Unavailable,
    WrongAccount,
    Invalid,
    Platform,
}

#[derive(Debug)]
pub struct SealedKeyError {
    pub failure: SealedKeyFailure,
    pub detail: String,
}

fn failed(failure: SealedKeyFailure, detail: impl ToString) -> SealedKeyError {
    SealedKeyError {
        failure,
        detail: detail.to_string(),
    }
}

fn invalid(detail: impl ToString) -> SealedKeyError {
    failed(SealedKeyFailure::Invalid, detail)
}

fn refused(refusal: Refusal) -> SealedKeyError {
    let failure = match refusal.failure {
        Failure::Cancelled => SealedKeyFailure::Cancelled,
        Failure::NotRecognised => SealedKeyFailure::NotRecognised,
        Failure::Missing => SealedKeyFailure::Missing,
        Failure::Unavailable => SealedKeyFailure::Unavailable,
        Failure::Platform => SealedKeyFailure::Platform,
    };
    failed(failure, refusal.detail)
}

fn stretch(phrase: String, seed: &mut SensitiveBytes64) -> Result<(), SealedKeyError> {
    mnemonic_to_seed(phrase, None, seed).map_err(invalid)
}

fn require_slot(slot: &str) -> Result<(), SealedKeyError> {
    if slot.is_empty()
        || !slot
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
    {
        return Err(invalid(format!("Invalid sealed key slot: {slot}")));
    }
    Ok(())
}

fn sealed_text_in(slot: &str, prompt: &str) -> Result<String, SealedKeyError> {
    require_slot(slot)?;
    let mut phrase = sealed_secret::read(slot, prompt).map_err(refused)?;
    String::from_utf8(std::mem::take(&mut phrase.0)).map_err(|error| {
        drop(SensitiveVec(error.into_bytes()));
        invalid("The sealed phrase is not text")
    })
}

fn sealed_seed_in(
    slot: &str,
    prompt: &str,
    seed: &mut SensitiveBytes64,
) -> Result<(), SealedKeyError> {
    stretch(sealed_text_in(slot, prompt)?, seed)
}

fn wormhole_address_ss58(address: &[u8; 32]) -> String {
    AccountId32::new(*address).to_ss58check()
}

fn public_key_at(
    seed: &SensitiveBytes64,
    account: &AccountPath,
) -> Result<AccountPublicKey, SealedKeyError> {
    dispatch!(account.scheme, dsa, hd, {
        let keypair = hd::derive_key_from_seed(seed, &account.path).map_err(invalid)?;
        let public_key = keypair.public().to_bytes().to_vec();
        Ok(AccountPublicKey {
            address: address_of(&public_key),
            public_key,
        })
    })
}

fn public_keys(
    seed: &SensitiveBytes64,
    accounts: &[AccountPath],
) -> Result<Vec<AccountPublicKey>, SealedKeyError> {
    accounts
        .iter()
        .map(|account| public_key_at(seed, account))
        .collect()
}

/// Refuses a key that is not the account the reviewed request named.
fn require_account(public_key: &[u8], address: &str) -> Result<(), SealedKeyError> {
    let derived = address_of(public_key);
    if derived != address {
        return Err(failed(
            SealedKeyFailure::WrongAccount,
            format!("This path derives {derived}, not {address}"),
        ));
    }
    Ok(())
}

fn sign_extrinsic_at(
    seed: &SensitiveBytes64,
    account: &AccountPath,
    address: &str,
    message: &[u8],
    spec_version: u32,
    entropy: Option<[u8; 32]>,
) -> Result<Vec<u8>, SealedKeyError> {
    let mut entropy = entropy;
    let hedge = entropy.as_mut().map(SensitiveBytes32::new);
    let context = signing_context::context_for_spec(spec_version);
    dispatch!(account.scheme, dsa, hd, {
        let keypair = hd::derive_key_from_seed(seed, &account.path).map_err(invalid)?;
        let public_key = keypair.public().to_bytes();
        require_account(&public_key, address)?;
        let signature = keypair
            .sign(message, context, hedge.as_ref())
            .map_err(|error| invalid(format!("Signing failed: {error:?}")))?;
        Ok([signature.as_slice(), public_key.as_slice()].concat())
    })
}

fn sign_near_at(
    seed: &SensitiveBytes64,
    account: &AccountPath,
    address: &str,
    transaction: &[u8],
    entropy: Option<[u8; 32]>,
) -> Result<Vec<u8>, SealedKeyError> {
    if account.scheme != DilithiumScheme::MlDsa65 {
        return Err(invalid(ML_DSA_65_ONLY));
    }
    let keypair = qp_rusty_crystals_hdwallet::ml_dsa_65::derive_key_from_seed(seed, &account.path)
        .map_err(invalid)?;
    let public_key = keypair.public().to_bytes();
    require_account(&public_key, address)?;
    sign_declared_transaction(keypair.secret(), &public_key, transaction, entropy).map_err(invalid)
}

/// Public keys from a phrase the caller holds (creation, import, restore). Never prompts.
pub fn derive_account_keys(
    phrase: String,
    accounts: Vec<AccountPath>,
) -> Result<Vec<AccountPublicKey>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    stretch(phrase, &mut seed)?;
    public_keys(&seed, &accounts)
}

/// Whether this device can currently enforce OS user presence. Never prompts.
pub fn seal_available() -> Result<bool, SealedKeyError> {
    sealed_secret::available().map_err(refused)
}

/// Whether a sealed recovery phrase currently exists in `slot`. Never prompts.
pub fn has_sealed_phrase_in_slot(slot: String) -> Result<bool, SealedKeyError> {
    require_slot(&slot)?;
    sealed_secret::stored(&slot).map_err(refused)
}

/// Seals `phrase` in `slot` behind OS user presence, replacing any existing phrase. Never prompts.
pub fn seal_phrase_in_slot(slot: String, phrase: String) -> Result<(), SealedKeyError> {
    require_slot(&slot)?;
    let phrase = SensitiveVec(phrase.into_bytes());
    sealed_secret::store(&slot, &phrase).map_err(refused)
}

/// Public keys of `accounts` derived from the sealed phrase in `slot`. One prompt for the batch.
pub fn sealed_account_keys_in_slot(
    slot: String,
    accounts: Vec<AccountPath>,
    prompt: String,
) -> Result<Vec<AccountPublicKey>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(&slot, &prompt, &mut seed)?;
    public_keys(&seed, &accounts)
}

/// `signature ‖ public_key` over a Quantus extrinsic payload from `slot`, refused unless `account` derives `address`. One prompt.
pub fn sealed_sign_extrinsic_in_slot(
    slot: String,
    account: AccountPath,
    address: String,
    message: Vec<u8>,
    spec_version: u32,
    entropy: Option<[u8; 32]>,
    prompt: String,
) -> Result<Vec<u8>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(&slot, &prompt, &mut seed)?;
    sign_extrinsic_at(&seed, &account, &address, &message, spec_version, entropy)
}

/// The sealed phrase in `slot`, for the screen that shows it. One prompt.
pub fn reveal_sealed_phrase_in_slot(
    slot: String,
    prompt: String,
) -> Result<String, SealedKeyError> {
    sealed_text_in(&slot, &prompt)
}

/// Removes the sealed phrase in `slot`. Never prompts; a missing phrase is not an error.
pub fn delete_sealed_phrase_in_slot(slot: String) -> Result<(), SealedKeyError> {
    require_slot(&slot)?;
    sealed_secret::delete(&slot).map_err(refused)
}

/// Public wormhole SS58 addresses at `paths` derived from the sealed phrase in `slot`. One prompt for the batch.
pub fn sealed_wormhole_addresses_in_slot(
    slot: String,
    paths: Vec<String>,
    prompt: String,
) -> Result<Vec<String>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(&slot, &prompt, &mut seed)?;
    paths
        .iter()
        .map(|path| {
            let pair = generate_wormhole_from_seed(&seed, path).map_err(invalid)?;
            Ok(wormhole_address_ss58(pair.address()))
        })
        .collect()
}

/// Mining-rewards inner hash (`0x`-prefixed `first_hash`) at `path` from the sealed phrase in `slot`. One prompt.
pub fn sealed_wormhole_first_hash_in_slot(
    slot: String,
    path: String,
    prompt: String,
) -> Result<String, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(&slot, &prompt, &mut seed)?;
    let pair = generate_wormhole_from_seed(&seed, &path).map_err(invalid)?;
    Ok(format!("0x{}", hex::encode(pair.first_hash())))
}

/// Computes `0x`-prefixed nullifiers for `targets` from the sealed phrase in `slot`, refusing any path
/// whose derived address does not match `expected_address`. One prompt for the batch; secrets never leave Rust.
pub fn sealed_wormhole_nullifiers_in_slot(
    slot: String,
    targets: Vec<WormholeNullifierTarget>,
    prompt: String,
) -> Result<Vec<String>, SealedKeyError> {
    if targets.is_empty() {
        return Ok(Vec::new());
    }
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(&slot, &prompt, &mut seed)?;
    let mut pairs = HashMap::new();
    let mut out = Vec::with_capacity(targets.len());
    for target in &targets {
        if !pairs.contains_key(&target.path) {
            let pair = generate_wormhole_from_seed(&seed, &target.path).map_err(invalid)?;
            pairs.insert(target.path.clone(), pair);
        }
        let pair = &pairs[&target.path];
        let derived = wormhole_address_ss58(pair.address());
        if derived != target.expected_address {
            return Err(failed(
                SealedKeyFailure::WrongAccount,
                format!(
                    "Wormhole path {} derives {derived}, not {}",
                    target.path, target.expected_address
                ),
            ));
        }
        let nullifier = nullifier_hex_for_secret(pair.secret().as_bytes(), target.transfer_count)
            .map_err(invalid)?;
        out.push(nullifier);
    }
    Ok(out)
}

/// Requests cancellation of an in-flight [`sealed_wormhole_generate_proofs_in_slot`] call between leaf proofs.
#[flutter_rust_bridge::frb(sync)]
pub fn cancel_sealed_wormhole_prove() {
    CANCEL_SEALED_WORMHOLE_PROVE.store(true, Ordering::SeqCst);
}

/// Proves a batch of wormhole leaf spends from the sealed phrase in `slot`. One prompt for the batch;
/// wormhole secrets are derived and wiped strictly inside Rust and never cross FFI.
pub fn sealed_wormhole_generate_proofs_in_slot(
    slot: String,
    inputs: Vec<SealedWormholeProofInput>,
    prompt: String,
) -> Result<Vec<ProofOutput>, SealedKeyError> {
    CANCEL_SEALED_WORMHOLE_PROVE.store(false, Ordering::SeqCst);
    if inputs.is_empty() {
        return Ok(Vec::new());
    }
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(&slot, &prompt, &mut seed)?;
    let mut outputs = Vec::with_capacity(inputs.len());
    for input in &inputs {
        if CANCEL_SEALED_WORMHOLE_PROVE.load(Ordering::SeqCst) {
            return Err(failed(
                SealedKeyFailure::Cancelled,
                "Wormhole proving cancelled",
            ));
        }
        let pair = generate_wormhole_from_seed(&seed, &input.path).map_err(invalid)?;
        let proof = prove_leaf_with_secret(
            pair.secret().as_bytes(),
            input.transfer_count,
            &input.wormhole_address,
            input.input_amount,
            &input.block_hash,
            input.block_number,
            &input.parent_hash,
            &input.state_root,
            &input.extrinsics_root,
            &input.digest,
            &input.zk_tree_root,
            &input.sorted_siblings_flat,
            &input.positions,
            &input.exit_account_1,
            input.output_amount_1,
            &input.exit_account_2,
            input.output_amount_2,
            input.volume_fee_bps,
            input.asset_id,
        )
        .map_err(invalid)?;
        outputs.push(proof);
    }
    Ok(outputs)
}

/// Whether a sealed recovery phrase currently exists on this device. Never prompts.
pub fn has_sealed_phrase() -> Result<bool, SealedKeyError> {
    has_sealed_phrase_in_slot(PHRASE_SLOT.to_string())
}

/// Seals `phrase` behind OS user presence, replacing any existing phrase. Never prompts.
pub fn seal_phrase(phrase: String) -> Result<(), SealedKeyError> {
    seal_phrase_in_slot(PHRASE_SLOT.to_string(), phrase)
}

/// Public keys of `accounts` derived from the sealed phrase. One prompt for the batch.
pub fn sealed_account_keys(
    accounts: Vec<AccountPath>,
    prompt: String,
) -> Result<Vec<AccountPublicKey>, SealedKeyError> {
    sealed_account_keys_in_slot(PHRASE_SLOT.to_string(), accounts, prompt)
}

/// `signature ‖ public_key` over a Quantus extrinsic payload, refused unless `account` derives `address`. One prompt.
pub fn sealed_sign_extrinsic(
    account: AccountPath,
    address: String,
    message: Vec<u8>,
    spec_version: u32,
    entropy: Option<[u8; 32]>,
    prompt: String,
) -> Result<Vec<u8>, SealedKeyError> {
    sealed_sign_extrinsic_in_slot(
        PHRASE_SLOT.to_string(),
        account,
        address,
        message,
        spec_version,
        entropy,
        prompt,
    )
}

/// `signature ‖ public_key` over a borsh NEAR `TransactionV0`, refused unless `account` is `address` and declared. One prompt.
pub fn sealed_sign_near(
    account: AccountPath,
    address: String,
    transaction: Vec<u8>,
    entropy: Option<[u8; 32]>,
    prompt: String,
) -> Result<Vec<u8>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed_in(PHRASE_SLOT, &prompt, &mut seed)?;
    sign_near_at(&seed, &account, &address, &transaction, entropy)
}

/// The sealed phrase itself, for the screen that shows it. One prompt.
pub fn reveal_sealed_phrase(prompt: String) -> Result<String, SealedKeyError> {
    reveal_sealed_phrase_in_slot(PHRASE_SLOT.to_string(), prompt)
}

/// Removes the sealed phrase. Never prompts; a missing phrase is not an error.
pub fn delete_sealed_phrase() -> Result<(), SealedKeyError> {
    delete_sealed_phrase_in_slot(PHRASE_SLOT.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::crypto::{
        generate_derived_keypair, set_default_ss58_prefix, sign_message_with_pubkey, to_account_id,
        verify_message,
    };
    use crate::api::near::{sign_near_transaction, tests::tx_for};
    use crate::sealed_secret::backend::device;

    const PHRASE: &str = "orchard answer curve patient visual flower maze noise retreat penalty cage small earth domain scan pitch bottom crunch theme club client swap slice raven";
    const PATH_87: &str = "m/44'/189189'/0'/0'/0'";
    const PATH_65: &str = "m/44'/189189'/0'/0'/1'";
    const ADDRESS_87: &str = "qzm5QCox8Dp5A3oSXZZYHD8YoYgPz7enykZb6RPUropdCyN5h";
    const ADDRESS_65: &str = "qzoyC4eRTrexYoutXABVsf61QJZxJim3iWvayRQwEjXWgA4mw";
    const SPEC: u32 = signing_context::EXTRINSIC_MIN_SPEC;

    fn account(path: &str, scheme: DilithiumScheme) -> AccountPath {
        AccountPath {
            path: path.to_string(),
            scheme,
        }
    }

    fn seed() -> SensitiveBytes64 {
        set_default_ss58_prefix(189);
        let mut seed = SensitiveBytes64::zeroed();
        stretch(PHRASE.to_string(), &mut seed).unwrap();
        seed
    }

    #[test]
    fn derives_and_signs_identically_to_keypair_path() {
        let seed = seed();
        let keys = derive_account_keys(
            PHRASE.to_string(),
            vec![
                account(PATH_87, DilithiumScheme::MlDsa87),
                account(PATH_65, DilithiumScheme::MlDsa65),
            ],
        )
        .unwrap();
        assert_eq!(keys[0].address, ADDRESS_87);
        assert_eq!(keys[1].address, ADDRESS_65);

        let message = b"payload";
        for (path, scheme, address) in [
            (PATH_87, DilithiumScheme::MlDsa87, ADDRESS_87),
            (PATH_65, DilithiumScheme::MlDsa65, ADDRESS_65),
        ] {
            let keypair = generate_derived_keypair(PHRASE.to_string(), path, scheme).unwrap();
            assert_eq!(to_account_id(&keypair), address);
            let signed =
                sign_extrinsic_at(&seed, &account(path, scheme), address, message, SPEC, None)
                    .unwrap();
            assert_eq!(
                signed,
                sign_message_with_pubkey(&keypair, message, None, SPEC)
            );
            let signature = &signed[..signed.len() - keypair.public_key.len()];
            assert!(verify_message(&keypair, message, signature, SPEC));
        }

        let kp65 = generate_derived_keypair(PHRASE.to_string(), PATH_65, DilithiumScheme::MlDsa65)
            .unwrap();
        let tx = tx_for(&kp65);
        assert_eq!(
            sign_near_at(
                &seed,
                &account(PATH_65, DilithiumScheme::MlDsa65),
                ADDRESS_65,
                &tx,
                None
            )
            .unwrap(),
            sign_near_transaction(&kp65, tx, None).unwrap()
        );
    }

    #[test]
    fn refuses_wrong_account_and_invalid_inputs() {
        let seed = seed();
        assert_eq!(
            sign_extrinsic_at(
                &seed,
                &account(PATH_87, DilithiumScheme::MlDsa87),
                ADDRESS_65,
                b"payload",
                SPEC,
                None
            )
            .unwrap_err()
            .failure,
            SealedKeyFailure::WrongAccount
        );
        assert_eq!(
            derive_account_keys(
                "not a phrase".to_string(),
                vec![account(PATH_87, DilithiumScheme::MlDsa87)]
            )
            .unwrap_err()
            .failure,
            SealedKeyFailure::Invalid
        );
    }

    #[test]
    fn sealed_operations_prompt_once_and_respect_availability() {
        set_default_ss58_prefix(189);
        assert!(!seal_available().unwrap());
        assert_eq!(
            seal_phrase(PHRASE.to_string()).unwrap_err().failure,
            SealedKeyFailure::Unavailable
        );

        device(|d| d.available = true);
        seal_phrase(PHRASE.to_string()).unwrap();
        assert!(has_sealed_phrase().unwrap());
        assert_eq!(device(|d| d.prompts), 0);

        let keys = sealed_account_keys(
            vec![account(PATH_65, DilithiumScheme::MlDsa65)],
            "prompt".to_string(),
        )
        .unwrap();
        assert_eq!(keys[0].address, ADDRESS_65);
        assert_eq!(reveal_sealed_phrase("prompt".to_string()).unwrap(), PHRASE);
        assert_eq!(device(|d| d.prompts), 2);

        device(|d| d.refusals = vec![Failure::Cancelled]);
        assert_eq!(
            reveal_sealed_phrase("prompt".to_string())
                .unwrap_err()
                .failure,
            SealedKeyFailure::Cancelled
        );

        delete_sealed_phrase().unwrap();
        assert!(!has_sealed_phrase().unwrap());
        assert_eq!(
            reveal_sealed_phrase("prompt".to_string())
                .unwrap_err()
                .failure,
            SealedKeyFailure::Missing
        );
    }

    #[test]
    fn multi_slot_and_wormhole_sealed_operations_match_unsealed_path() {
        use crate::api::crypto::{derive_wormhole, derive_wormhole_addresses};
        use crate::api::wormhole::compute_nullifier;

        set_default_ss58_prefix(189);
        device(|d| d.available = true);

        let slot0 = "mobile_wallet_recovery_phrase_0".to_string();
        let slot1 = "mobile_wallet_recovery_phrase_1".to_string();
        assert_eq!(
            seal_phrase_in_slot("bad-slot!".to_string(), PHRASE.to_string())
                .unwrap_err()
                .failure,
            SealedKeyFailure::Invalid
        );

        seal_phrase_in_slot(slot0.clone(), PHRASE.to_string()).unwrap();
        assert!(has_sealed_phrase_in_slot(slot0.clone()).unwrap());
        assert!(!has_sealed_phrase_in_slot(slot1.clone()).unwrap());

        let w_paths = vec![
            "m/44'/189189189'/0'/0'/0'".to_string(),
            "m/44'/189189189'/0'/1'/0'".to_string(),
        ];
        let expected_addrs =
            derive_wormhole_addresses(PHRASE.to_string(), w_paths.clone()).unwrap();
        let sealed_addrs =
            sealed_wormhole_addresses_in_slot(slot0.clone(), w_paths.clone(), "prompt".to_string())
                .unwrap();
        assert_eq!(sealed_addrs, expected_addrs);

        let pair0 = derive_wormhole(PHRASE.to_string(), &w_paths[0]).unwrap();
        let first_hash = sealed_wormhole_first_hash_in_slot(
            slot0.clone(),
            w_paths[0].clone(),
            "prompt".to_string(),
        )
        .unwrap();
        assert_eq!(first_hash, format!("0x{}", hex::encode(&pair0.first_hash)));

        let expected_nullifier = format!(
            "0x{}",
            hex::encode(compute_nullifier(pair0.secret.clone(), 42).unwrap())
        );
        let nullifiers = sealed_wormhole_nullifiers_in_slot(
            slot0.clone(),
            vec![WormholeNullifierTarget {
                path: w_paths[0].clone(),
                expected_address: expected_addrs[0].clone(),
                transfer_count: 42,
            }],
            "prompt".to_string(),
        )
        .unwrap();
        assert_eq!(nullifiers, vec![expected_nullifier]);

        let wrong = sealed_wormhole_nullifiers_in_slot(
            slot0.clone(),
            vec![WormholeNullifierTarget {
                path: w_paths[0].clone(),
                expected_address: expected_addrs[1].clone(),
                transfer_count: 42,
            }],
            "prompt".to_string(),
        )
        .unwrap_err();
        assert_eq!(wrong.failure, SealedKeyFailure::WrongAccount);

        delete_sealed_phrase_in_slot(slot0.clone()).unwrap();
        assert!(!has_sealed_phrase_in_slot(slot0).unwrap());
    }
}
