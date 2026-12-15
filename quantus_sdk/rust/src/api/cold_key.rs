//! The cold wallet's signing key, used inside Rust without handing signing
//! material to Dart.
//!
//! The recovery phrase is kept in [`crate::sealed_secret`]: the OS releases it
//! for one operation behind user presence and Rust wipes the phrase, seed, and
//! derived secret key before returning. None of these functions is `sync`, so
//! prompts never block the UI thread.

use crate::api::crypto::{address_of, dispatch, DilithiumScheme};
use crate::api::near::{sign_declared, NearPayloadKind, ML_DSA_65_ONLY};
use crate::sealed_secret::{self, Failure, Refusal, SensitiveVec};
use crate::signing_context;
use qp_rusty_crystals_hdwallet::{mnemonic_to_seed, SensitiveBytes32, SensitiveBytes64};

const PHRASE_SLOT: &str = "cold_wallet_recovery_phrase";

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

fn sealed_text(prompt: &str) -> Result<String, SealedKeyError> {
    let mut phrase = sealed_secret::read(PHRASE_SLOT, prompt).map_err(refused)?;
    String::from_utf8(std::mem::take(&mut phrase.0)).map_err(|error| {
        drop(SensitiveVec(error.into_bytes()));
        invalid("The sealed phrase is not text")
    })
}

fn sealed_seed(prompt: &str, seed: &mut SensitiveBytes64) -> Result<(), SealedKeyError> {
    stretch(sealed_text(prompt)?, seed)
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
    kind: NearPayloadKind,
    payload: &[u8],
    entropy: Option<[u8; 32]>,
) -> Result<Vec<u8>, SealedKeyError> {
    if account.scheme != DilithiumScheme::MlDsa65 {
        return Err(invalid(ML_DSA_65_ONLY));
    }
    let keypair = qp_rusty_crystals_hdwallet::ml_dsa_65::derive_key_from_seed(seed, &account.path)
        .map_err(invalid)?;
    let public_key = keypair.public().to_bytes();
    require_account(&public_key, address)?;
    sign_declared(kind, keypair.secret(), &public_key, payload, entropy).map_err(invalid)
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

/// Whether a sealed recovery phrase currently exists on this device. Never prompts.
pub fn has_sealed_phrase() -> Result<bool, SealedKeyError> {
    sealed_secret::stored(PHRASE_SLOT).map_err(refused)
}

/// Seals `phrase` behind OS user presence, replacing any existing phrase. Never prompts.
pub fn seal_phrase(phrase: String) -> Result<(), SealedKeyError> {
    let phrase = SensitiveVec(phrase.into_bytes());
    sealed_secret::store(PHRASE_SLOT, &phrase).map_err(refused)
}

/// Public keys of `accounts` derived from the sealed phrase. One prompt for the batch.
pub fn sealed_account_keys(
    accounts: Vec<AccountPath>,
    prompt: String,
) -> Result<Vec<AccountPublicKey>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed(&prompt, &mut seed)?;
    public_keys(&seed, &accounts)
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
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed(&prompt, &mut seed)?;
    sign_extrinsic_at(&seed, &account, &address, &message, spec_version, entropy)
}

/// `signature ‖ public_key` over what `kind` says `payload` is for NEAR, refused unless it decodes as that, `account` is `address`, and it is the key a transaction or delegate action declares. One prompt.
pub fn sealed_sign_near(
    account: AccountPath,
    address: String,
    kind: NearPayloadKind,
    payload: Vec<u8>,
    entropy: Option<[u8; 32]>,
    prompt: String,
) -> Result<Vec<u8>, SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed(&prompt, &mut seed)?;
    sign_near_at(&seed, &account, &address, kind, &payload, entropy)
}

/// The sealed phrase itself, for the screen that shows it. One prompt.
pub fn reveal_sealed_phrase(prompt: String) -> Result<String, SealedKeyError> {
    sealed_text(&prompt)
}

/// Removes the sealed phrase. Never prompts; a missing phrase is not an error.
pub fn delete_sealed_phrase() -> Result<(), SealedKeyError> {
    sealed_secret::delete(PHRASE_SLOT).map_err(refused)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::crypto::{
        generate_derived_keypair, set_default_ss58_prefix, sign_message_with_pubkey, to_account_id,
        verify_message,
    };
    use crate::api::near::{
        sign_near_payload,
        tests::{delegate_for, tx_for},
    };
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
        let ml65 = account(PATH_65, DilithiumScheme::MlDsa65);
        let message = borsh::to_vec(&(
            "Login to app".to_string(),
            [1u8; 32],
            "app.near".to_string(),
            None::<String>,
        ))
        .unwrap();
        for (kind, payload) in [
            (NearPayloadKind::Transaction, tx_for(&kp65)),
            (NearPayloadKind::DelegateAction, delegate_for(&kp65)),
            (NearPayloadKind::Message, message),
        ] {
            assert_eq!(
                sign_near_at(&seed, &ml65, ADDRESS_65, kind, &payload, None).unwrap(),
                sign_near_payload(&kp65, kind, payload.clone(), None).unwrap()
            );
            assert_eq!(
                sign_near_at(&seed, &ml65, ADDRESS_87, kind, &payload, None)
                    .unwrap_err()
                    .failure,
                SealedKeyFailure::WrongAccount
            );
            // Signed only as the kind the review showed.
            let other = match kind {
                NearPayloadKind::Transaction => NearPayloadKind::DelegateAction,
                _ => NearPayloadKind::Transaction,
            };
            assert_eq!(
                sign_near_at(&seed, &ml65, ADDRESS_65, other, &payload, None)
                    .unwrap_err()
                    .failure,
                SealedKeyFailure::Invalid
            );
        }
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
}
