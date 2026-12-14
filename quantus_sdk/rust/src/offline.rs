use crate::api::{
    cold_key::{failed, invalid, sealed_seed, SealedKeyError, SealedKeyFailure},
    offline::{OfflineReview, ViewingRange},
    wormhole::{
        self, nullifier_bytes, pad_digest_logs, vec_to_digest, wormhole_derivation_path,
        DEFAULT_NUM_LEAF_PROOFS, DIGEST_LOGS_SIZE, SCALE_DOWN_FACTOR,
    },
};
use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    ChaCha20Poly1305, Nonce,
};
use parity_scale_codec::Decode;
use plonky2::{
    hash::poseidon2::hash_no_pad_bytes,
    plonk::{
        circuit_data::{CommonCircuitData, VerifierCircuitData, VerifierOnlyCircuitData},
        proof::ProofWithPublicInputs,
    },
    util::serialization::DefaultGateSerializer,
};
use qp_rusty_crystals_hdwallet::{generate_wormhole_from_seed, SensitiveBytes64, WormholePair};
use qp_wormhole_circuit::{
    block_header::header::HeaderInputs,
    inputs::{CircuitInputs, ParsePrivateBatchPublicInputs, PrivateCircuitInputs},
    sensitive::Secret,
    zk_merkle_proof::ZkLeafData,
};
use qp_wormhole_inputs::{BytesDigest, PrivateBatchPublicInputs, PublicCircuitInputs};
use qp_zk_circuits_common::{
    circuit::{wormhole_private_batch_circuit_config, C, D, F},
    zk_merkle::{is_canonical_hash, ZkMerkleProof, MAX_DEPTH},
};
use rand::{rngs::OsRng, RngCore};
use std::{collections::HashSet, path::Path};

type Id = [u8; 32];
const NO_CHANGE: u32 = u32::MAX;
const AEAD_NONCE_LEN: usize = 12;
const AEAD_TAG_LEN: usize = 16;

pub fn seal_bytes(key: &[u8], aad: &[u8], plaintext: &[u8]) -> Result<Vec<u8>, String> {
    let cipher = ChaCha20Poly1305::new_from_slice(key).map_err(|_| "Invalid encryption key")?;
    let mut nonce = [0u8; AEAD_NONCE_LEN];
    OsRng.fill_bytes(&mut nonce);
    let ciphertext = cipher
        .encrypt(
            &Nonce::from(nonce),
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| "Encryption failed")?;
    let mut out = Vec::with_capacity(AEAD_NONCE_LEN + ciphertext.len());
    out.extend_from_slice(&nonce);
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

pub fn open_bytes(key: &[u8], aad: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    if data.len() < AEAD_NONCE_LEN + AEAD_TAG_LEN {
        return Err("Corrupted encrypted viewing data".into());
    }
    let cipher = ChaCha20Poly1305::new_from_slice(key).map_err(|_| "Invalid encryption key")?;
    let (nonce_bytes, ciphertext) = data.split_at(AEAD_NONCE_LEN);
    let nonce: [u8; AEAD_NONCE_LEN] = nonce_bytes
        .try_into()
        .map_err(|_| "Corrupted encrypted viewing data")?;
    cipher
        .decrypt(
            &Nonce::from(nonce),
            Payload {
                msg: ciphertext,
                aad,
            },
        )
        .map_err(|_| "Viewing data authentication failed".into())
}

fn derive_key(seed: &SensitiveBytes64, branch: u8, index: u32) -> Result<WormholePair, SealedKeyError> {
    let path = wormhole_derivation_path(branch, index).map_err(invalid)?;
    generate_wormhole_from_seed(seed, &path).map_err(invalid)
}

fn unlock(prompt: &str, expected: Option<&[u8]>) -> Result<(SensitiveBytes64, Id), SealedKeyError> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed(prompt, &mut seed)?;
    let account = *derive_key(&seed, 0, 0)?.address();
    if expected.is_some_and(|id| id != account) {
        return Err(failed(
            SealedKeyFailure::WrongAccount,
            "Encrypted account does not match this device",
        ));
    }
    Ok((seed, account))
}

fn digest(bytes: Id) -> Result<BytesDigest, String> {
    vec_to_digest(&bytes, "field")
}

fn pair_nullifier(pair: &WormholePair, count: u64) -> Result<Id, String> {
    Ok(nullifier_bytes(digest(*pair.secret().as_bytes())?, count))
}

pub fn view_page(
    start_receive: u32,
    receive: u16,
    start_change: u32,
    change: u16,
    prompt: &str,
) -> Result<Vec<u8>, SealedKeyError> {
    if receive > 200 || change > 200 || receive + change == 0 {
        return Err(invalid("Invalid address range"));
    }
    let (seed, account) = unlock(prompt, None)?;
    let mut data = Vec::with_capacity(32 + (receive as usize + change as usize) * 64);
    data.extend_from_slice(&account);
    for (branch, start, len) in [(0, start_receive, receive), (1, start_change, change)] {
        for offset in 0..len {
            let index = start
                .checked_add(offset.into())
                .ok_or_else(|| invalid("Address range overflow"))?;
            let pair = derive_key(&seed, branch, index)?;
            data.extend_from_slice(pair.address());
            data.extend_from_slice(&pair_nullifier(&pair, 0).map_err(invalid)?);
        }
    }
    Ok(data)
}

pub fn sync(
    account: &[u8],
    ranges: &[ViewingRange],
    prompt: &str,
) -> Result<Vec<u8>, SealedKeyError> {
    let total: usize = ranges.iter().map(|r| r.count as usize).sum();
    if ranges.is_empty() || ranges.len() > 64 || total == 0 || total > 65535 {
        return Err(invalid("Invalid sync size"));
    }
    for range in ranges {
        if range.count == 0 {
            return Err(invalid("Empty sync range"));
        }
        wormhole_derivation_path(range.branch, range.index).map_err(invalid)?;
        range
            .first
            .checked_add(u64::from(range.count - 1))
            .ok_or_else(|| invalid("Transfer counter overflow"))?;
    }
    let (seed, _) = unlock(prompt, Some(account))?;
    let mut data = Vec::with_capacity(total * 32);
    for range in ranges {
        let pair = derive_key(&seed, range.branch, range.index)?;
        for offset in 0..range.count {
            let count = range.first + u64::from(offset);
            data.extend_from_slice(&pair_nullifier(&pair, count).map_err(invalid)?);
        }
    }
    Ok(data)
}

struct Header {
    height: u32,
    hash: Id,
    parent: Id,
    state: Id,
    extrinsics: Id,
    root: Id,
    digest: [u8; DIGEST_LOGS_SIZE],
}

#[derive(Decode)]
struct Leaf {
    branch: u8,
    index: u32,
    owner: Id,
    count: u64,
    asset: u32,
    value: u128,
}

struct Input {
    leaf: Leaf,
    path: ZkMerkleProof,
    amount: u32,
}

pub struct Payment {
    pub review: OfflineReview,
    header: Header,
    inputs: Vec<Input>,
    recipient: Id,
    fee_bps: u32,
}

fn decode<T: Decode>(data: &mut &[u8]) -> Result<T, String> {
    T::decode(data).map_err(|_| "Truncated payment request".into())
}

fn take_slice<'a>(data: &mut &'a [u8], len: usize) -> Result<&'a [u8], String> {
    if data.len() < len {
        return Err("Truncated payment request".into());
    }
    let (head, tail) = data.split_at(len);
    *data = tail;
    Ok(head)
}

pub fn parse(mut data: &[u8], expected_fee_bps: u32) -> Result<Payment, String> {
    let _: [u8; 16] = decode(&mut data)?;
    let (batch, batches): (u16, u16) = decode(&mut data)?;
    let (height, hash, parent, state, extrinsics, root): (u32, Id, Id, Id, Id, Id) =
        decode(&mut data)?;
    let digest_len: u16 = decode(&mut data)?;
    let raw_digest = take_slice(&mut data, digest_len as usize)?;
    let header_digest = pad_digest_logs(raw_digest)?;
    let h = Header {
        height,
        hash,
        parent,
        state,
        extrinsics,
        root,
        digest: header_digest,
    };
    let (fee, recipient, amount, change_index, n, depth): (u32, Id, u64, u32, u8, u8) =
        decode(&mut data)?;
    if batch == 0
        || batch > batches
        || fee != expected_fee_bps
        || fee >= 10_000
        || amount == 0
        || amount > u32::MAX as u64
        || recipient == [0; 32]
        || !is_canonical_hash(&recipient)
        || h.hash == [0; 32]
        || !is_canonical_hash(&h.root)
        || n == 0
        || n as usize > DEFAULT_NUM_LEAF_PROOFS
        || depth == 0
        || depth as usize > MAX_DEPTH
        || (change_index != NO_CHANGE && change_index >= 1 << 31)
        || data.len() != n as usize * (65 + 96 * depth as usize)
    {
        return Err("Invalid payment parameters".into());
    }
    let header = HeaderInputs::new(
        digest(h.parent)?,
        h.height,
        digest(h.state)?,
        digest(h.extrinsics)?,
        digest(h.root)?,
        &h.digest,
    )
    .map_err(|e| e.to_string())?;
    if *header.block_hash() != h.hash {
        return Err("Block header hash mismatch".into());
    }
    let mut seen = HashSet::new();
    let mut inputs = Vec::with_capacity(n as usize);
    let mut total = 0u64;
    let mut remainder = 0u64;
    for _ in 0..n {
        let leaf: Leaf = decode(&mut data)?;
        let scaled =
            u32::try_from(leaf.value / SCALE_DOWN_FACTOR).map_err(|_| "Invalid deposit value")?;
        if leaf.branch > 1
            || leaf.index >= 1 << 31
            || leaf.asset != 0
            || scaled == 0
            || !is_canonical_hash(&leaf.owner)
            || !seen.insert((leaf.owner, leaf.count))
        {
            return Err("Invalid or repeated deposit".into());
        }
        let preimage = ZkLeafData::new(leaf.owner, leaf.count, leaf.asset, scaled, 0, 0, fee);
        let hash = hash_no_pad_bytes(&preimage.collect_for_hash());
        let siblings = (0..depth)
            .map(|_| decode(&mut data))
            .collect::<Result<Vec<_>, _>>()?;
        let path = ZkMerkleProof::from_unsorted(0, siblings, hash, h.root)?;
        if !path.verify() {
            return Err("Deposit Merkle path does not match the header".into());
        }
        total += scaled as u64;
        remainder += (leaf.value % SCALE_DOWN_FACTOR) as u64;
        inputs.push(Input {
            leaf,
            path,
            amount: scaled,
        });
    }
    if !data.is_empty() {
        return Err("Trailing payment data".into());
    }
    let net = total * (10_000 - fee as u64) / 10_000;
    let change = u32::try_from(
        net.checked_sub(amount)
            .ok_or("Payment exceeds available amount")?,
    )
    .map_err(|_| "Change overflow")?;
    if (change == 0) != (change_index == NO_CHANGE) {
        return Err("Inconsistent change index".into());
    }
    let review = OfflineReview {
        batch,
        batches,
        recipient: recipient.to_vec(),
        amount: amount as u32,
        change_index: (change != 0).then_some(change_index),
        change,
        fee: total - net,
        remainder,
        height: h.height,
        inputs: n,
    };
    Ok(Payment {
        review,
        header: h,
        inputs,
        recipient,
        fee_bps: fee,
    })
}

pub fn prove(
    account: &[u8],
    body: &[u8],
    expected_fee_bps: u32,
    bins_dir: &str,
    prompt: &str,
) -> Result<Vec<u8>, SealedKeyError> {
    let p = parse(body, expected_fee_bps).map_err(invalid)?;
    let (seed, _) = unlock(prompt, Some(account))?;
    let change = match p.review.change_index {
        Some(i) => *derive_key(&seed, 1, i)?.address(),
        None => [0; 32],
    };
    if change == p.recipient {
        return Err(invalid("Recipient equals change"));
    }
    for input in &p.inputs {
        let l = &input.leaf;
        if *derive_key(&seed, l.branch, l.index)?.address() != l.owner {
            return Err(failed(
                SealedKeyFailure::WrongAccount,
                "Deposit ownership mismatch",
            ));
        }
        if l.owner == change {
            return Err(invalid("Input owner equals change address"));
        }
    }
    let h = p.header;
    let mut pay = p.review.amount;
    let mut refund = p.review.change;
    let mut proofs = Vec::with_capacity(p.inputs.len());
    for input in p.inputs {
        let l = input.leaf;
        let pair = derive_key(&seed, l.branch, l.index)?;
        let paid = pay.min(input.amount);
        pay -= paid;
        let returned = refund.min(input.amount - paid);
        refund -= returned;
        let secret_digest = digest(*pair.secret().as_bytes()).map_err(invalid)?;
        let private = PrivateCircuitInputs {
            secret: Secret::from(secret_digest),
            transfer_count: l.count,
            unspendable_account: digest(l.owner).map_err(invalid)?,
            parent_hash: digest(h.parent).map_err(invalid)?,
            state_root: digest(h.state).map_err(invalid)?,
            extrinsics_root: digest(h.extrinsics).map_err(invalid)?,
            digest: h.digest,
            zk_tree_root: h.root,
            zk_merkle_siblings: input.path.siblings,
            zk_merkle_positions: input.path.positions,
        };
        let public = PublicCircuitInputs {
            asset_id: 0,
            output_amount_1: paid,
            output_amount_2: returned,
            volume_fee_bps: p.fee_bps,
            nullifier: digest(nullifier_bytes(secret_digest, l.count)).map_err(invalid)?,
            exit_account_1: digest(p.recipient).map_err(invalid)?,
            exit_account_2: digest(if returned == 0 { [0; 32] } else { change }).map_err(invalid)?,
            block_hash: digest(h.hash).map_err(invalid)?,
            block_number: h.height,
            input_amount: input.amount,
        };
        let proof = qp_wormhole_prover::build_fresh()
            .commit(&CircuitInputs { private, public })
            .and_then(|prover| prover.prove())
            .map_err(|e| invalid(format!("Unable to prove deposit: {e}")))?;
        proofs.push(proof);
    }
    drop(seed);
    if pay != 0 || refund != 0 {
        return Err(invalid("Incomplete payment"));
    }
    wormhole::aggregate_leaf_proofs(proofs, Path::new(bins_dir)).map_err(invalid)
}

pub fn verify(
    body: &[u8],
    expected_fee_bps: u32,
    proof: Vec<u8>,
    change: &[u8],
    nullifiers: &[Vec<u8>],
    bins_dir: &str,
) -> Result<(), String> {
    let p = parse(body, expected_fee_bps)?;
    if proof.is_empty()
        || nullifiers.len() != p.inputs.len()
        || change.len() != 32
        || (p.review.change == 0) != (change == [0; 32])
        || p.recipient == change
    {
        return Err("Mismatched proof response".into());
    }
    let dir = wormhole::versioned_bins_dir(Path::new(bins_dir));
    let read = |name: &str| std::fs::read(dir.join(name)).map_err(|e| e.to_string());
    let common = CommonCircuitData::<F, D>::from_bytes(
        read("private_batch_common.bin")?,
        &DefaultGateSerializer,
    )
    .map_err(|e| e.to_string())?;
    if common.config != wormhole_private_batch_circuit_config()
        || common.num_public_inputs
            != 8 + DEFAULT_NUM_LEAF_PROOFS * qp_wormhole_inputs::PUBLIC_INPUTS_FELTS_LEN
    {
        return Err("Unsupported verifier".into());
    }
    let verifier_only =
        VerifierOnlyCircuitData::<C, D>::from_bytes(read("private_batch_verifier.bin")?)
            .map_err(|e| e.to_string())?;
    let parsed = ProofWithPublicInputs::<F, C, D>::from_bytes(proof.clone(), &common)
        .map_err(|e| e.to_string())?;
    if parsed.to_bytes() != proof {
        return Err("Noncanonical proof".into());
    }
    let pis = PrivateBatchPublicInputs::try_from_felts(&parsed.public_inputs)
        .map_err(|e| e.to_string())?;
    VerifierCircuitData {
        common,
        verifier_only,
    }
    .verify(parsed)
    .map_err(|e| e.to_string())?;
    if *pis.block_data.block_hash != p.header.hash
        || pis.block_data.block_number != p.header.height
        || pis.volume_fee_bps != p.fee_bps
        || pis.asset_id != 0
    {
        return Err("Proof anchor or fee mismatch".into());
    }
    let mut expected = vec![(p.recipient.to_vec(), p.review.amount)];
    if p.review.change > 0 {
        expected.push((change.to_vec(), p.review.change));
    }
    let mut exits = pis
        .account_data
        .iter()
        .filter(|o| o.summed_output_amount != 0)
        .map(|o| (o.exit_account.to_vec(), o.summed_output_amount))
        .collect::<Vec<_>>();
    exits.sort();
    expected.sort();
    let unique: HashSet<_> = nullifiers.iter().collect();
    if exits != expected
        || unique.len() != nullifiers.len()
        || nullifiers.iter().any(|n| {
            n.as_slice() == [0; 32]
                || pis
                    .nullifiers
                    .iter()
                    .filter(|v| v.as_ref() == n.as_slice())
                    .count()
                    != 1
        })
    {
        return Err("Proof payouts or nullifiers do not match".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        api::cold_key::{delete_sealed_phrase, seal_phrase},
        sealed_secret::{backend::device, Failure},
    };
    use parity_scale_codec::Encode;
    use qp_zk_circuits_common::zk_merkle::hash_node;

    const TEST_FEE: u32 = 4;

    fn pair() -> Vec<u8> {
        device(|d| d.available = true);
        seal_phrase("abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about".to_string()).unwrap();
        view_page(0, 1, 0, 1, "test").unwrap()
    }

    fn request(owner: Id, count: u8, digest_bytes: &[u8]) -> Vec<u8> {
        let mut leaves = [[0u8; 32]; 16];
        for i in 0..count {
            let leaf = ZkLeafData::new(owner, i.into(), 0, 100, 0, 0, TEST_FEE);
            leaves[i as usize] = hash_no_pad_bytes(&leaf.collect_for_hash());
        }
        let parents: [Id; 4] = std::array::from_fn(|i| {
            hash_node(leaves[4 * i..4 * i + 4].try_into().unwrap()).unwrap()
        });
        let root = hash_node(&parents).unwrap();
        let id = [1u8; 32];
        let padded = pad_digest_logs(digest_bytes).unwrap();
        let head = HeaderInputs::new(
            digest(id).unwrap(),
            8,
            digest(id).unwrap(),
            digest(id).unwrap(),
            digest(root).unwrap(),
            &padded,
        )
        .unwrap();
        let mut body = (
            [0u8; 16],
            1u16,
            1u16,
            8u32,
            *head.block_hash(),
            id,
            id,
            id,
            root,
            digest_bytes.len() as u16,
        )
            .encode();
        body.extend_from_slice(digest_bytes);
        body.extend(
            (
                TEST_FEE,
                [2u8; 32],
                u64::from(count) * 100 - 20,
                0u32,
                count,
                2u8,
            )
                .encode(),
        );
        for i in 0..count as usize {
            body.extend((0u8, 0u32, owner, i as u64, 0u32, 100 * SCALE_DOWN_FACTOR).encode());
            for (j, hash) in leaves.iter().enumerate() {
                if i != j && i / 4 == j / 4 {
                    body.extend(hash);
                }
            }
            for (j, hash) in parents.iter().enumerate() {
                if i / 4 != j {
                    body.extend(hash);
                }
            }
        }
        body
    }

    #[test]
    fn aead_seal_and_open_authenticates_payload_and_aad() {
        let key = [7u8; 32];
        let aad = b"genesis:account";
        let plain = b"viewing book payload";
        let ct = seal_bytes(&key, aad, plain).unwrap();
        assert_eq!(open_bytes(&key, aad, &ct).unwrap(), plain);
        assert!(open_bytes(&key, b"other", &ct).is_err());
        assert!(open_bytes(&[8u8; 32], aad, &ct).is_err());
        let mut tampered = ct.clone();
        *tampered.last_mut().unwrap() ^= 1;
        assert!(open_bytes(&key, aad, &tampered).is_err());
        assert!(open_bytes(&key, aad, &ct[..10]).is_err());
    }

    #[test]
    fn sealed_errors_preserve_failure_kind() {
        let page = pair();
        device(|d| d.refusals = vec![Failure::Cancelled]);
        assert_eq!(
            view_page(0, 1, 0, 1, "test").unwrap_err().failure,
            SealedKeyFailure::Cancelled
        );
        let ranges = [ViewingRange {
            branch: 0,
            index: 0,
            first: 0,
            count: 1,
        }];
        assert_eq!(
            sync(&page[96..128], &ranges, "test").unwrap_err().failure,
            SealedKeyFailure::WrongAccount
        );
        delete_sealed_phrase().unwrap();
        assert_eq!(
            view_page(0, 1, 0, 1, "test").unwrap_err().failure,
            SealedKeyFailure::Missing
        );
    }

    #[test]
    fn sealed_ranges_short_digest_and_review() {
        let page = pair();
        assert_eq!(page.len(), 160);
        assert_eq!(page[..32], page[32..64]);
        let ranges = [ViewingRange {
            branch: 0,
            index: 0,
            first: 0,
            count: 137,
        }];
        let ns = sync(&page[..32], &ranges, "test").unwrap();
        assert_eq!(ns.len(), 137 * 32);
        assert_eq!(&ns[..32], &page[64..96]);
        assert_ne!(ns[..32], ns[32..64]);

        // Both short and full 110-byte digests parse and verify identically.
        for digest_len in [0usize, 37, DIGEST_LOGS_SIZE] {
            let body = request(page[..32].try_into().unwrap(), 1, &vec![0u8; digest_len]);
            let p = parse(&body, TEST_FEE).unwrap();
            assert_eq!(
                (p.review.amount, p.review.change, p.review.fee),
                (80, 19, 1)
            );
            assert!(parse(&body, TEST_FEE + 1).is_err());
        }

        let body = request(page[..32].try_into().unwrap(), 1, &[0u8; 32]);
        for pos in [24, 56, 180, 218, 266, 324, body.len() - 1] {
            let mut bad = body.clone();
            bad[pos] ^= 1;
            assert!(parse(&bad, TEST_FEE).is_err(), "offset {pos}");
        }
        assert!(parse(&body[1..], TEST_FEE).is_err());
        let mut wrong_branch = body;
        // Input starts after 184 (header prefix) + 2 (digest_len) + 32 (digest) + 50 (payment + dims) = 268.
        wrong_branch[268] = 1;
        assert_eq!(
            prove(&page[..32], &wrong_branch, TEST_FEE, "", "test")
                .unwrap_err()
                .failure,
            SealedKeyFailure::WrongAccount
        );
    }

    #[test]
    #[ignore = "Builds and runs the production ZK circuits. Run with --release"]
    fn offline_proof_roundtrip() {
        let page = pair();
        for count in [1u8, 7] {
            let body = request(page[..32].try_into().unwrap(), count, &[0u8; 32]);
            let tmp = tempfile::tempdir().unwrap();
            let dir = tmp.path().to_str().unwrap().to_owned();
            wormhole::ensure_circuit_binaries(dir.clone()).unwrap();
            let proof = prove(&page[..32], &body, TEST_FEE, &dir, "test").unwrap();
            let mut envelope = vec![0; 134];
            envelope.extend_from_slice(&proof);
            let mut frames = crate::api::ur::encode_ur(envelope.clone(), Some(800)).unwrap();
            assert!(frames.len() <= 256);
            frames.reverse();
            assert_eq!(crate::api::ur::decode_ur(frames).unwrap(), envelope);
            let ns = sync(
                &page[..32],
                &[ViewingRange {
                    branch: 0,
                    index: 0,
                    first: 0,
                    count: count.into(),
                }],
                "test",
            )
            .unwrap()
            .chunks_exact(32)
            .map(|b| b.to_vec())
            .collect::<Vec<_>>();
            let change = &page[96..128];
            verify(&body, TEST_FEE, proof.clone(), change, &ns, &dir).unwrap();
            assert!(verify(&body, TEST_FEE, proof.clone(), change, &[vec![1; 32]], &dir).is_err());
            let mut wrong = body.clone();
            wrong[222] ^= 1;
            assert!(verify(&wrong, TEST_FEE, proof, change, &ns, &dir).is_err());
        }
    }
}
