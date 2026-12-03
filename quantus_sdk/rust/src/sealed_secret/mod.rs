//! A secret the device releases for one use at a time, after authenticating
//! its owner via OS user presence (biometrics with device passcode fallback on
//! iOS and Android 11+, or strong biometrics on Android 7–10).
//!
//! The operating system enforces authentication, not this process: the iOS
//! keychain or Android Keystore holds the secret and prompts on every [`read`].
//! Nothing here caches a released secret or authentication. The secret never
//! syncs and never leaves the device, and the operating system destroys it when
//! the screen lock is removed.

use std::ops::Deref;
use std::sync::{Mutex, MutexGuard, PoisonError};

/// Byte buffer wiped on drop (with `black_box` to prevent dead-store elimination).
pub(crate) struct SensitiveVec(pub(crate) Vec<u8>);

impl Deref for SensitiveVec {
    type Target = [u8];
    fn deref(&self) -> &[u8] {
        &self.0
    }
}

impl Drop for SensitiveVec {
    fn drop(&mut self) {
        self.0.fill(0);
        core::hint::black_box(self.0.as_mut_slice());
    }
}

#[cfg(target_os = "ios")]
#[path = "ios.rs"]
mod backend;
#[cfg(target_os = "android")]
#[path = "android.rs"]
mod backend;
#[cfg(all(test, not(any(target_os = "ios", target_os = "android"))))]
#[path = "memory.rs"]
pub(crate) mod backend;
#[cfg(not(any(test, target_os = "ios", target_os = "android")))]
#[path = "unsupported.rs"]
mod backend;

static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

fn one_at_a_time() -> MutexGuard<'static, ()> {
    ONE_AT_A_TIME.lock().unwrap_or_else(PoisonError::into_inner)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[cfg_attr(not(any(target_os = "ios", target_os = "android")), allow(dead_code))]
pub(crate) enum Failure {
    /// The prompt was dismissed.
    Cancelled,
    /// No match, or the device has locked authentication.
    NotRecognised,
    /// The slot is empty: never sealed, or destroyed by the operating system.
    Missing,
    /// The device has no screen lock or cannot prompt right now.
    Unavailable,
    /// The platform refused for a reason of its own, named in the detail.
    Platform,
}

#[derive(Debug)]
pub(crate) struct Refusal {
    pub(crate) failure: Failure,
    pub(crate) detail: String,
}

pub(crate) fn refusal(failure: Failure, detail: impl ToString) -> Refusal {
    Refusal {
        failure,
        detail: detail.to_string(),
    }
}

/// Whether this device can currently enforce OS user presence. Never prompts.
pub(crate) fn available() -> Result<bool, Refusal> {
    backend::available()
}

/// Whether a usable secret is currently sealed in `slot`. Never prompts.
pub(crate) fn stored(slot: &str) -> Result<bool, Refusal> {
    let _turn = one_at_a_time();
    backend::stored(slot)
}

/// Seals `secret` in `slot`, replacing any existing item. Never prompts, and
/// refuses when the device cannot enforce user presence.
pub(crate) fn store(slot: &str, secret: &[u8]) -> Result<(), Refusal> {
    let _turn = one_at_a_time();
    if !backend::available()? {
        return Err(refusal(
            Failure::Unavailable,
            "This device cannot enforce user presence now",
        ));
    }
    backend::store(slot, secret)
}

/// Takes the secret out of `slot` for one use. Blocks on the system prompt.
pub(crate) fn read(slot: &str, prompt: &str) -> Result<SensitiveVec, Refusal> {
    let _turn = one_at_a_time();
    backend::read(slot, prompt)
}

/// Removes the secret in `slot`. Never prompts; an empty slot is not an error.
pub(crate) fn delete(slot: &str) -> Result<(), Refusal> {
    let _turn = one_at_a_time();
    backend::delete(slot)
}

#[cfg(test)]
mod tests {
    use super::backend::device;
    use super::*;

    const SLOT: &str = "slot";

    #[test]
    fn refuses_to_store_without_device_lock() {
        assert!(!available().unwrap());
        let error = store(SLOT, b"secret").unwrap_err();
        assert_eq!(error.failure, Failure::Unavailable);
        assert!(!stored(SLOT).unwrap());
    }

    #[test]
    fn prompts_on_every_read_and_never_otherwise() {
        device(|d| d.available = true);
        assert!(available().unwrap());
        store(SLOT, b"secret").unwrap();
        assert!(stored(SLOT).unwrap());
        assert_eq!(device(|d| d.prompts), 0);

        assert_eq!(&read(SLOT, "prompt").unwrap()[..], b"secret");
        assert_eq!(&read(SLOT, "prompt").unwrap()[..], b"secret");
        assert_eq!(device(|d| d.prompts), 2);

        delete(SLOT).unwrap();
        delete(SLOT).unwrap();
        assert!(!stored(SLOT).unwrap());
        assert_eq!(
            read(SLOT, "prompt").err().unwrap().failure,
            Failure::Missing
        );
    }
}
