use crate::offline;

pub struct ViewingRange {
    pub branch: u8,
    pub index: u32,
    pub first: u64,
    pub count: u16,
}

pub struct OfflineReview {
    pub batch: u16,
    pub batches: u16,
    pub recipient: Vec<u8>,
    pub amount: u32,
    pub change_index: Option<u32>,
    pub change: u32,
    pub fee: u64,
    pub remainder: u64,
    pub height: u32,
    pub inputs: u8,
}

#[flutter_rust_bridge::frb(sync)]
pub fn offline_digest(data: Vec<u8>) -> Vec<u8> {
    blake3::hash(&data).as_bytes().to_vec()
}

pub fn sealed_view_page(
    start_receive: u32,
    receive: u16,
    start_change: u32,
    change: u16,
    prompt: String,
) -> Result<Vec<u8>, String> {
    offline::view_page(start_receive, receive, start_change, change, &prompt)
}

pub fn sealed_view_sync(
    account: Vec<u8>,
    ranges: Vec<ViewingRange>,
    prompt: String,
) -> Result<Vec<u8>, String> {
    offline::sync(&account, &ranges, &prompt)
}

pub fn review_offline_payment(body: Vec<u8>) -> Result<OfflineReview, String> {
    Ok(offline::parse(&body)?.review)
}

pub fn sealed_offline_payment(
    account: Vec<u8>,
    body: Vec<u8>,
    bins_dir: String,
    prompt: String,
) -> Result<Vec<u8>, String> {
    offline::prove(&account, &body, bins_dir, &prompt)
}

pub fn verify_offline_payment(
    body: Vec<u8>,
    proof: Vec<u8>,
    change: Vec<u8>,
    nullifiers: Vec<Vec<u8>>,
    bins_dir: String,
) -> Result<(), String> {
    offline::verify(&body, proof, &change, &nullifiers, &bins_dir)
}
