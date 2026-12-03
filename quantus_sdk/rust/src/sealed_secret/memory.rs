//! In-memory sealed store for host Rust unit tests.

use super::{refusal, Failure, Refusal, SensitiveVec};
use std::cell::RefCell;
use std::collections::HashMap;

#[derive(Default)]
pub(crate) struct Device {
    pub(crate) available: bool,
    pub(crate) prompts: u32,
    pub(crate) refusals: Vec<Failure>,
    slots: HashMap<String, Vec<u8>>,
}

thread_local! {
    static DEVICE: RefCell<Device> = RefCell::new(Device::default());
}

pub(crate) fn device<T>(change: impl FnOnce(&mut Device) -> T) -> T {
    DEVICE.with(|device| change(&mut device.borrow_mut()))
}

pub(crate) fn available() -> Result<bool, Refusal> {
    device(|d| Ok(d.available))
}

pub(crate) fn stored(slot: &str) -> Result<bool, Refusal> {
    device(|d| Ok(d.slots.contains_key(slot)))
}

pub(crate) fn store(slot: &str, secret: &[u8]) -> Result<(), Refusal> {
    device(|d| {
        d.slots.insert(slot.to_string(), secret.to_vec());
        Ok(())
    })
}

pub(crate) fn read(slot: &str, _prompt: &str) -> Result<SensitiveVec, Refusal> {
    device(|d| {
        let Some(secret) = d.slots.get(slot) else {
            return Err(refusal(Failure::Missing, "Empty slot"));
        };
        d.prompts += 1;
        if !d.refusals.is_empty() {
            return Err(refusal(d.refusals.remove(0), "Refused by the test"));
        }
        Ok(SensitiveVec(secret.clone()))
    })
}

pub(crate) fn delete(slot: &str) -> Result<(), Refusal> {
    device(|d| {
        d.slots.remove(slot);
        Ok(())
    })
}
