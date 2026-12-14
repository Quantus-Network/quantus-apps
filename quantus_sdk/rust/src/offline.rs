use crate::api::{
    cold_key::sealed_seed,
    offline::{OfflineReview, ViewingRange},
    wormhole::{self, DEFAULT_NUM_LEAF_PROOFS, SCALE_DOWN_FACTOR},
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
    nullifier::Nullifier,
    sensitive::Secret,
    zk_merkle_proof::ZkLeafData,
};
use qp_wormhole_inputs::{PrivateBatchPublicInputs, PublicCircuitInputs};
use qp_zk_circuits_common::{
    circuit::{wormhole_private_batch_circuit_config, C, D, F},
    utils::digest_to_bytes,
    zk_merkle::{is_canonical_hash, ZkMerkleProof, MAX_DEPTH},
};
use std::{collections::HashSet, path::Path};

type Id = [u8; 32];
const NO_CHANGE: u32 = u32::MAX;
const FEE: u32 = 4;

fn key(seed: &SensitiveBytes64, branch: u8, index: u32) -> Result<WormholePair, String> {
    if branch > 1 || index >= 1 << 31 {
        return Err("Invalid encrypted account path".into());
    }
    generate_wormhole_from_seed(seed, &format!("m/44'/189189189'/0'/{branch}'/{index}'"))
        .map_err(|e| e.to_string())
}

fn unlock(prompt: &str, expected: Option<&[u8]>) -> Result<(SensitiveBytes64, Id), String> {
    let mut seed = SensitiveBytes64::zeroed();
    sealed_seed(prompt, &mut seed).map_err(|e| e.detail)?;
    let account = *key(&seed, 0, 0)?.address();
    if expected.is_some_and(|id| id != account) {
        return Err("Wrong encrypted account".into());
    }
    Ok((seed, account))
}

fn digest(bytes: Id) -> Result<qp_wormhole_inputs::BytesDigest, String> {
    bytes
        .try_into()
        .map_err(|_| "Invalid field encoding".into())
}
fn nullifier(pair: &WormholePair, count: u64) -> Result<Id, String> {
    Ok(*digest_to_bytes(
        Nullifier::from_preimage(digest(*pair.secret().as_bytes())?, count).hash,
    ))
}

pub fn view_page(
    start_receive: u32,
    receive: u16,
    start_change: u32,
    change: u16,
    prompt: &str,
) -> Result<Vec<u8>, String> {
    if receive > 200 || change > 200 || receive + change == 0 {
        return Err("Invalid address range".into());
    }
    let (seed, account) = unlock(prompt, None)?;
    let mut data = account.to_vec();
    for (branch, start, len) in [(0, start_receive, receive), (1, start_change, change)] {
        for offset in 0..len {
            let pair = key(
                &seed,
                branch,
                start
                    .checked_add(offset.into())
                    .ok_or("Address range overflow")?,
            )?;
            data.extend(pair.address());
            data.extend(nullifier(&pair, 0)?);
        }
    }
    Ok(data)
}

pub fn sync(account: &[u8], ranges: &[ViewingRange], prompt: &str) -> Result<Vec<u8>, String> {
    if ranges.is_empty()
        || ranges.len() > 64
        || ranges.iter().map(|r| r.count as usize).sum::<usize>() > 65535
    {
        return Err("Invalid sync size".into());
    }
    let (seed, _) = unlock(prompt, Some(account))?;
    let mut data = Vec::new();
    for range in ranges {
        if range.count == 0 {
            return Err("Empty sync range".into());
        }
        let pair = key(&seed, range.branch, range.index)?;
        for offset in 0..range.count {
            data.extend(nullifier(
                &pair,
                range
                    .first
                    .checked_add(offset.into())
                    .ok_or("Transfer counter overflow")?,
            )?);
        }
    }
    Ok(data)
}

#[derive(Decode)]
struct Header {
    height: u32,
    hash: Id,
    parent: Id,
    state: Id,
    extrinsics: Id,
    root: Id,
    digest: [u8; 110],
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
}

fn decode<T: Decode>(data: &mut &[u8]) -> Result<T, String> {
    T::decode(data).map_err(|_| "Truncated payment request".into())
}

pub fn parse(mut data: &[u8]) -> Result<Payment, String> {
    let _: [u8; 16] = decode(&mut data)?;
    let (batch, batches): (u16, u16) = decode(&mut data)?;
    let h: Header = decode(&mut data)?;
    let (fee, recipient, amount, change_index, n, depth): (u32, Id, u64, u32, u8, u8) =
        decode(&mut data)?;
    if batch == 0
        || batch > batches
        || fee != FEE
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
    let mut inputs = Vec::new();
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
    let net = total * (10000 - fee as u64) / 10000;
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
    })
}

pub fn prove(
    account: &[u8],
    body: &[u8],
    bins_dir: String,
    prompt: &str,
) -> Result<Vec<u8>, String> {
    let p = parse(body)?;
    let (seed, _) = unlock(prompt, Some(account))?;
    let change = match p.review.change_index {
        Some(i) => *key(&seed, 1, i)?.address(),
        None => [0; 32],
    };
    if change == p.recipient {
        return Err("Recipient equals change".into());
    }
    for input in &p.inputs {
        let l = &input.leaf;
        if *key(&seed, l.branch, l.index)?.address() != l.owner || l.owner == change {
            return Err("Deposit ownership or change mismatch".into());
        }
    }
    let h = p.header;
    let mut pay = p.review.amount;
    let mut refund = p.review.change;
    let mut proofs = Vec::with_capacity(p.inputs.len());
    for input in p.inputs {
        let l = input.leaf;
        let pair = key(&seed, l.branch, l.index)?;
        let paid = pay.min(input.amount);
        pay -= paid;
        let returned = refund.min(input.amount - paid);
        refund -= returned;
        let private = PrivateCircuitInputs {
            secret: Secret::from(digest(*pair.secret().as_bytes())?),
            transfer_count: l.count,
            unspendable_account: digest(l.owner)?,
            parent_hash: digest(h.parent)?,
            state_root: digest(h.state)?,
            extrinsics_root: digest(h.extrinsics)?,
            digest: h.digest,
            zk_tree_root: h.root,
            zk_merkle_siblings: input.path.siblings,
            zk_merkle_positions: input.path.positions,
        };
        let public = PublicCircuitInputs {
            asset_id: 0,
            output_amount_1: paid,
            output_amount_2: returned,
            volume_fee_bps: FEE,
            nullifier: digest(nullifier(&pair, l.count)?)?,
            exit_account_1: digest(p.recipient)?,
            exit_account_2: digest(if returned == 0 { [0; 32] } else { change })?,
            block_hash: digest(h.hash)?,
            block_number: h.height,
            input_amount: input.amount,
        };
        let proof = qp_wormhole_prover::build_fresh()
            .commit(&CircuitInputs { private, public })
            .and_then(|p| p.prove())
            .map_err(|e| format!("Unable to prove deposit: {e}"))?;
        proofs.push(proof.to_bytes());
    }
    drop(seed);
    if pay != 0 || refund != 0 {
        return Err("Incomplete payment".into());
    }
    wormhole::aggregate_proofs(proofs, bins_dir)
}

pub fn verify(
    body: &[u8],
    proof: Vec<u8>,
    change: &[u8],
    nullifiers: &[Vec<u8>],
    bins_dir: &str,
) -> Result<(), String> {
    let p = parse(body)?;
    if proof.len() != 151_156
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
        || pis.volume_fee_bps != FEE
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
    use crate::{api::cold_key::seal_phrase, sealed_secret::backend::device};
    use parity_scale_codec::Encode;
    use qp_zk_circuits_common::zk_merkle::hash_node;

    fn pair() -> Vec<u8> {
        device(|d| d.available = true);
        seal_phrase("abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about".to_string()).unwrap();
        view_page(0, 1, 0, 1, "test").unwrap()
    }

    fn request(owner: Id, count: u8) -> Vec<u8> {
        let mut leaves = [[0u8; 32]; 16];
        for i in 0..count {
            let leaf = ZkLeafData::new(owner, i.into(), 0, 100, 0, 0, FEE);
            leaves[i as usize] = hash_no_pad_bytes(&leaf.collect_for_hash());
        }
        let parents: [Id; 4] = std::array::from_fn(|i| {
            hash_node(leaves[4 * i..4 * i + 4].try_into().unwrap()).unwrap()
        });
        let root = hash_node(&parents).unwrap();
        let id = [1u8; 32];
        let head = HeaderInputs::new(
            digest(id).unwrap(),
            8,
            digest(id).unwrap(),
            digest(id).unwrap(),
            digest(root).unwrap(),
            &[0; 110],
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
            [0u8; 110],
        )
            .encode();
        body.extend(
            (
                FEE,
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
    fn sealed_ranges_and_review() {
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
        assert!(sync(&page[96..128], &ranges, "test").is_err());
        let body = request(page[..32].try_into().unwrap(), 1);
        let p = parse(&body).unwrap();
        assert_eq!(
            (p.review.amount, p.review.change, p.review.fee),
            (80, 19, 1)
        );
        for pos in [24, 56, 180, 294, 342, 400, 409, body.len() - 1] {
            let mut bad = body.clone();
            bad[pos] ^= 1;
            assert!(parse(&bad).is_err(), "offset {pos}");
        }
        assert!(parse(&body[1..]).is_err());
        let mut wrong_branch = body;
        wrong_branch[344] = 1;
        assert!(prove(&page[..32], &wrong_branch, String::new(), "test")
            .unwrap_err()
            .contains("ownership"));
    }

    #[test]
    #[ignore = "Builds and runs the production ZK circuits. Run with --release"]
    fn offline_proof_roundtrip() {
        let page = pair();
        for count in [1u8, 7] {
            let body = request(page[..32].try_into().unwrap(), count);
            let tmp = tempfile::tempdir().unwrap();
            let dir = tmp.path().to_str().unwrap().to_owned();
            wormhole::ensure_circuit_binaries(dir.clone()).unwrap();
            let proof = prove(&page[..32], &body, dir.clone(), "test").unwrap();
            let mut envelope = vec![0; 134];
            envelope.extend_from_slice(&proof);
            let mut frames = crate::api::ur::encode_ur(envelope.clone(), Some(800)).unwrap();
            assert_eq!(frames.len(), 190);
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
            verify(&body, proof.clone(), change, &ns, &dir).unwrap();
            assert!(verify(&body, proof.clone(), change, &[vec![1; 32]], &dir).is_err());
            let mut wrong = body.clone();
            wrong[298] ^= 1;
            assert!(verify(&wrong, proof, change, &ns, &dir).is_err());
        }
    }
}
