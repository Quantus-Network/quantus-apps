//! Platforms with no sealed store.

use super::{refusal, Failure, Refusal, SensitiveVec};

fn unsupported<T>() -> Result<T, Refusal> {
    Err(refusal(
        Failure::Platform,
        "This platform has no sealed store",
    ))
}

pub(crate) fn available() -> Result<bool, Refusal> {
    unsupported()
}

pub(crate) fn stored(_slot: &str) -> Result<bool, Refusal> {
    unsupported()
}

pub(crate) fn store(_slot: &str, _secret: &[u8]) -> Result<(), Refusal> {
    unsupported()
}

pub(crate) fn read(_slot: &str, _prompt: &str) -> Result<SensitiveVec, Refusal> {
    unsupported()
}

pub(crate) fn delete(_slot: &str) -> Result<(), Refusal> {
    unsupported()
}
