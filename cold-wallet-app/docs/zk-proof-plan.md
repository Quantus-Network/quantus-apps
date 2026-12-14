# Offline proving for encrypted accounts

**Implementation plan and protocol v1** · Based on `quantus-apps` at `d84baef8` and `chain` at `75fe2ccc`.

The cold wallet authorizes a payment by producing the complete Wormhole private-batch proof. Mobile discovers deposits, checks spent status, prepares the request and broadcasts the result. A normal payment needs one animated QR in each direction per batch. The existing chain accepts an unsigned `verifyPrivateBatch` extrinsic. This design requires no additional signing account, relayer, circuit change or network connection on cold.

### Using this implementation

1. Open the account switcher on the offline device and choose **Encrypted account**. Choose the network, leave the first index at zero and export 20 or 200 addresses on each branch.
2. In an existing mobile wallet with encrypted accounts enabled, open **Add account → Encrypted cold wallet**. Scan the export and compare fingerprints. The mobile app checks both branches and shows any unchecked deposits.
3. Select **Sync with cold wallet** to fill gaps. On cold, use **Scan Transaction** and review the requested ranges. Scan each reply on mobile. For regular mining payouts, use **Frequent payouts** on mobile to preload a selected address.
4. Send from the paired account as usual. Compare the recipient, amount and batch number on both screens. Approve on cold and scan the proof on mobile. If interrupted, reopen the account menu and choose **Resume payment** for the reserved batch. A later batch requires its own approval.

In v1 both address branches advance together. When extending, enter the next index shown by mobile on cold. Only the mobile device tracks which pages it has imported. Cold shows each requested branch, index and transfer counter range before sharing nullifiers. It checks the account against the sealed seed after authentication.

## 1. Viewing and nullifiers

**No Merkle proof is needed to compute a nullifier.** The [Rust SDK](../../quantus_sdk/rust/src/api/wormhole.rs) calls `Nullifier::from_preimage(address_secret, transfer_count)`. The chain assigns a zero-based counter per canonical recipient, incrementing once per recorded leaf. The global leaf index locates a Merkle proof and plays no part in that computation. A single large credit can produce several leaves.

Use the [existing encrypted account paths](../../quantus_sdk/lib/src/services/hd_wallet_service.dart) for the first release. The account level is fixed at zero for each seed. A mobile wallet slot or transparent account index must never change the path.

| Branch | Path | Default export | Large export |
| --- | --- | --- | --- |
| Receive | `m/44'/189189189'/0'/0'/i'` | 0–19 | 0–199 |
| Change | `m/44'/189189189'/0'/1'/i'` | 0–19 | 0–199 |

Receive index zero identifies the account. These two branches cover encrypted balance, activity, receive and change. There is no third branch for fees. Pair a transparent account separately if wanted.

### Pairing and address discovery

1. **Cold exports a viewing package.** After user presence, derive the requested addresses inside Rust. For each address export the 32-byte account ID and the 32-byte public nullifier value `N` for count zero. Never serialize the circuit's whole nullifier object, which includes the secret. Exclude the mnemonic, seed, address secrets and rewards preimages.
2. **Mobile imports the package.** Compare a fingerprint of the complete package on both screens. Store it encrypted at rest, scoped to genesis and account. Anyone who copies it can link deposits and covered spends. Keep it out of logs, telemetry and public QR sharing. Remove it and its derived caches on wallet removal or logout.
3. **Mobile checks both branches independently.** Batch-read [Wormhole.TransferCount](../../quantus_sdk/lib/generated/bell/pallets/wormhole.dart) at one block for all imported addresses. A value of 137 means counts 0 through 136 have been assigned. A fully spent address still has history and may receive more. Use the highest used or reserved index on each branch for sequential allocation. Keep checking previously used addresses, including old mining destinations. Never stop at the first zero balance.
4. **Fetch the actual deposits.** Page through the [indexed transfers](../../quantus_sdk/lib/src/services/wormhole_utxo_service.dart) for addresses with activity. The chain counter spans assets. Use each eligible native deposit's exact `transferCount` to find its cached nullifier. Compare at a common indexed height. If the indexer is behind, show “Updating history” and retry the network lookup before declaring a gap. Keep spent status separate from nullifier coverage. The indexer matches `BLAKE3(N)` under `wormhole_nullifier.nullifier_hash`. The node takes `N` directly in `Wormhole.UsedNullifiers`.
5. **Extend address coverage.** Offer another page for the affected branch when five unused addresses remain. Default to the next 20, with up to 200 available for busy accounts or recovery. Validate the account, contiguous range and fingerprint. Never wrap indices or issue an uncovered address. On restore, continue until each branch has a gap of 20 consecutive never-used addresses, following the [SDK discovery convention](../../quantus_sdk/lib/src/services/account_discovery_service.dart). Scan every imported page in full. Allow manual extension past a gap for addresses used on another device. Exhausting an address range and exhausting nullifiers at one address are independent events.

### When mobile asks for a sync

Mobile computes the missing set on pairing, on each [encrypted account refresh](../../wallet_core/lib/utils/polling_refresh_scope.dart) and before coin selection. Subtract locally covered counts from observed eligible counts per address, coalesce consecutive missing counts into ranges, and combine ranges across both branches. Imported coverage survives a pull-to-refresh that clears network caches.

When an address needs a repeat-deposit sync, offer a reserve of 20 counts starting at its current on-chain counter. Skip values already held. Keep this reserve local until matching deposits arrive. For future refill hints, measure the consecutive coverage from the latest counter, independently of any older gaps. Only addresses with an active reserve get low-coverage reminders.

| Situation | Mobile experience |
| --- | --- |
| All deposits covered | Finish pairing or refresh without another scan. |
| Missing history on import | Offer **Sync with cold wallet** and **Later** once, with the number of deposits to check. |
| New uncovered deposit | Update one persistent account banner. Show the verified spendable amount and the number of unchecked deposits separately. Keep receiving and spending verified funds available. Never open a scanner during background refresh. |
| Payment needs unchecked funds | Offer **Sync with cold wallet** before reporting insufficient funds. Preserve the draft, then rerun selection and review after sync. |
| Frequent payout address has five or fewer future counts left | Offer a quiet refill on that account. Let the user initiate it early from account settings. Dismissing it leaves the covered balance usable. |

### What the user scans

1. **Mobile → cold.** Tapping **Sync with cold wallet** freezes the requested ranges, shows a QR and prompts the user to scan it on cold. There are no manual path, index or count fields.
2. **Cold → mobile.** The cold scanner opens a **Share viewing data** review with the account, affected addresses and requested ranges. Explain that this lets mobile identify spent deposits, including any future coverage requested. After approval, derive the values inside Rust and display a reply QR. No payment is authorized. No amounts, leaf indices, Merkle proofs or block headers cross the gap.
3. **Mobile finishes.** Tap **Scan reply**, verify the account, request digest, page position, count and fingerprint, and save each validated page atomically. Look up spent status and update the balance. Keep progress across interruption and re-evaluate deposits that arrived during the scan. Never overwrite a conflicting cached value.

### Mining example

Mobile finds 137 native credits at receive index 0, with consecutive counts 0–136. Pairing already supplied count 0. Mobile needs 136 additional values to reconstruct history. For a reused address, propose 20 future counts in the same request. The single range is `(receive, index 0, start 1, length 156)`, covering 1–156 inclusive. Counts 137–156 cover the next 20 leaf credits. With consecutive credits, the refill hint appears after 15 more. A credit can split into multiple leaves, so the count tracks leaves rather than blocks mined.

Offer **Frequent payouts** on a selected receive address for miners who want to preload before mining or raise the reserve to 100. That costs 3,200 bytes for one address. Keep ordinary unused addresses at count zero only. The [miner app](../../miner-app/lib/src/services/miner_wallet_service.dart) defaults to receive index 0 for a mnemonic, while an existing miner can keep paying an older receive index after the wallet rotates. Track the actual address. Mining setup and sharing a rewards inner hash are separate from viewing sync.

## 2. One batch from review to settlement

| Step | Responsibility |
| --- | --- |
| Mobile prepares | Reuse [coin selection](../../quantus_sdk/lib/src/services/wormhole_coin_selection.dart), reserve the selected inputs and a fresh change index if needed. Check spent status on the node. Choose one recent canonical block containing every selected deposit. Fetch `chain_getHeader(hash)` and `zkTree_getMerkleProof(leafIndex, hash)` for every input at that exact hash. Match the returned leaf index, recipient, count, asset and amount against the plan. Check the returned hash of each leaf, common depth and root. |
| Cold reviews | Decode bounded data before unlocking. Check the supported network and circuit, recompute the block hash including the ZK root, hash each leaf and verify each path against that root. Compute the batch fee, exact recipient payment and remaining change. Display network, account, recipient address with checkphrase, amount, fee, change and batch number. Label the header as supplied by mobile. Offline checks establish internal consistency. Only the network can establish canonicality, freshness and unspent status. |
| Cold proves | After approval and OS authentication, use the [sealed Rust key path](../../quantus_sdk/rust/src/api/cold_key.rs) to rederive the account, every input owner, each nullifier and the change destination. Check them against the reviewed request and local account before proving. Derive change exclusively from branch 1. Build leaf proofs and aggregate locally with the existing seven-slot prover and dummy padding. Return only the private batch. Discard intermediate proofs and wipe secret buffers on every exit. |
| Mobile verifies and submits | Require a matching outstanding request. Verify the canonical proof bytes with the pinned private-batch verifier. Compare block hash and height, asset, fee, all nonzero payouts and expected real nullifiers. Compare payouts by account after grouping. Real nullifiers must each occur once, in any order, alongside randomized padding. Recheck block retention, canonical hash and unspent status. Submit via the [existing unsigned extrinsic path](../../quantus_sdk/lib/src/services/wormhole_send_service.dart). Reconcile pending inputs and change with actual inclusion and exit events. |

### How the SDK's leaf proof splits across devices

The QR carries the network portion of the private witness as well as public data. “Private” in the circuit describes what the proof hides. Some private inputs come directly from the node.

| Source | Public inputs to each leaf proof | Private inputs to each leaf proof |
| --- | --- | --- |
| Header and Merkle witness from mobile | Block hash and height | Parent hash, state root, extrinsics root, digest, ZK root, siblings and positions reconstructed on cold |
| Deposit from mobile | Asset and quantized input amount | Transfer count and deposit address, checked against the derived owner |
| Cold derivation | Nullifier and change destination when used | Address secret |
| Reviewed payment and local rules | Recipient, two output amounts and fee rate | None |

The private aggregate hides individual input amounts, groups payouts by destination and shuffles nullifiers. Use the verified aggregate's public inputs for the mobile checks above. The nonce, account ID and genesis in the QR are application checks outside the proof. The proof commits to the anchor block, which mobile must match to its configured chain.

Reject mixed roots, duplicated inputs, invalid encodings, unsupported assets, out-of-range values, zero recipients and inconsistent change. Derive per-leaf payouts from the ordered inputs and the approved batch payment. Never accept a caller-specified change address or allow an unaccounted remainder.

The checked-in profile uses native asset 0, a quantum of `10^10` base units (0.01 QTC) and 4 basis points. Quantize inputs individually. The net spendable output is `floor(sum(inputQuanta) × (10000 − feeBps) / 10000)`. Show any sub-quantum remainder separately from the volume fee. Require the recipient plus change to equal that net exactly. Check grouped outputs fit the circuit's u32 limits. Match these rules against shipped metadata and the supported verifier profile.

### Recovery and cancellation

Process more than seven inputs in separately approved batches with their own anchors. Show the amount authorized in each batch. Save reservations before displaying a request. Once a proof is shown, anyone holding it can submit the approved payment while the anchor remains valid. Cancelling a scan cannot revoke it. Preserve pending state across restarts and ambiguous submission failures. Reconcile against chain state before retrying, including partial completion. Pool acceptance alone does not confirm payout.

The bundled runtime retains 4,096 block hashes. Use that window with a submission margin and request a fresh proof if the anchor expires or changes. The current software wallet's one-hour pending timeout can elapse while an exported proof is still usable. Track the anchor and reserved inputs separately. For an uncertain payment, never automatically start a replacement with different inputs while the original can still settle.

## 3. Binary QR format

Reuse [animated UR](https://github.com/BlockchainCommons/Research/blob/master/papers/bcr-2020-005-ur.md) and the current `ur:quantus-sign-request` transport. Dispatch by binary magic and exact message kind before the existing JSON signing decoder. Keep Quantus v1 and NEAR v2 unchanged. Reject an unknown version, wrong direction, wrong scan context, invalid length, trailing bytes or unsupported profile. Use fixed-width little-endian integers and binary hashes and addresses. Send the binary message directly through the existing UR byte-string encoder.

Every message starts with 102 bytes in the following order.

| Field | Bytes | Meaning |
| --- | ---: | --- |
| Magic, version, kind | 4 + 1 + 1 | ASCII `QZKP`, version 1, kind from the table below |
| Genesis hash | 32 | Match the configured network on both devices |
| Account ID | 32 | Receive address at index 0 as raw bytes |
| Profile ID | 32 | Agreed identifier pinned to the derivation rules, verifier, arity, fee and scale |

The following layouts give fields in wire order. Each response references the BLAKE3 digest of the entire canonical request, including its random 16-byte nonce. This correlates messages. The digest cannot establish proof validity or authenticate a sender. Compare fingerprints for viewing imports and syncs. Verify the proof itself for payments.

| Kind and direction | Body | Total bytes |
| --- | --- | ---: |
| 1 · View page, cold → mobile | Receive start u32, count u16, change start u32, count u16. Then receive records followed by change records, each in ascending order, each `address[32] + N(0)[32]`. Up to 200 per branch. | 114 + 64 × addresses |
| 2 · Nullifier request, mobile → cold | Nonce, range count u16, then `branch u8 + index u32 + firstTransferCount u64 + length u16` per range. | 120 + 15 × ranges |
| 3 · Nullifier reply, cold → mobile | Request digest, page number u16, page count u16, values on page u16, then 32-byte values of N in request order. | 140 + 32 × values on page |
| 4 · Prove request, mobile → cold | Batch and header fields below, then 1–7 inputs. | 446 + inputs × (65 + 96 × depth) |
| 5 · Proof reply, cold → mobile | Request digest followed by one canonical private-batch proof with its public inputs. | 134 + proof size |

Restrict sync to exported addresses. Require 1–64 sorted, non-overlapping ranges with positive lengths, checked u64 endpoints and at most 65,535 total values per approval. Split longer histories into further requests. Return consecutive pages of 2,000 values, with a shorter last page if needed. Use one-based page numbers and derive the expected page count and lengths from the frozen request. Let the user rescan a missed page under the same request. Reject mixed requests and conflicting duplicates. A newly generated request asks only for remaining gaps.

### Prove request detail

| Group | Bytes | Fields in order |
| --- | ---: | --- |
| Common | 102 | Prefix above |
| Request | 20 | Nonce, one-based batch number u16, batch count u16 |
| Anchor | 274 | Height u32, block hash, parent hash, state root, extrinsics root, ZK tree root (five 32-byte values), 110-byte SCALE-encoded header digest for the supported profile |
| Payment | 48 | Fee bps u32, recipient ID [32], batch payment in quanta u64, change index u32 (`0xffffffff` for none) |
| Dimensions | 2 | Number of real inputs u8, common depth u8 (1–16) |
| Each input | 65 + 96 × depth | Branch u8, index u32, raw 60-byte SCALE leaf, three 32-byte siblings per level from leaf to root |

Each leaf contains recipient [32], transfer count u64, asset ID u32 and base-unit amount u128. Keep leaf indices on mobile for retrieval. Omit the redundant leaf hash, derived positions, secret, nullifier, individual exit assignments and proving artifacts from the request. Reject unsupported digest sizes instead of truncating. Generate or ship compatible circuit artifacts locally on cold. The [SDK dependencies](../../quantus_sdk/rust/Cargo.toml) use 4.4.0 sources with a 4.3.0-compatible Wormhole circuit. Pin compatibility by actual verifier parameters.

### Transport measurements

The current [app limits](../../quantus_sdk/rust/src/api/ur.rs) are 256 frames and 2,953 characters per frame. The pinned `quantus_ur` 1.6.0 library also caps reconstructed CBOR at 200 KiB. The [cold defaults](../lib/providers/settings_providers.dart) are 300 bytes per frame and 10 frames per second. The [QR encoder](../../quantus_sdk/lib/src/utils/ur_qr.dart) enforces the app limits.

| Message | Binary bytes | Frames at 300 B | Frames at 800 B |
| --- | ---: | ---: | ---: |
| Default viewing package, 20 + 20 | 2,674 | 9 | 4 |
| Large viewing package, 200 + 200 | 25,714 | 86 | 33 |
| Sync request for one range | 135 | 1 | 1 |
| Mining example, 156 nullifiers | 5,132 | 18 | 7 |
| Full sync page, 2,000 nullifiers | 64,140 | 214 | 81 |
| One input, depth 16 | 2,047 | 7 | 3 |
| Seven inputs, depth 16 | 11,653 | 39 | 15 |
| Private proof with response envelope | 151,290 | **505, exceeds limit** | **190** |

The local chain fixture `pallets/wormhole/test-data/private_batch.hex` decodes to 151,156 bytes. This agrees with the [Quantus Wormhole documentation](https://docs.quantus.com/deep-dives/wormhole/). The [release-mode Rust test](../../quantus_sdk/rust/src/offline.rs) generates and verifies fresh one- and seven-input proofs with synthetic deposits and a mock device key store. It round-trips each proof through UR in reverse frame order with 134 bytes reserved for the envelope. [Native Dart tests](../../quantus_sdk/test/zk_native_test.dart) cover the actual envelope, scanner accumulator, mobile preparation against mocked RPC, Rust review and viewing sync.

Run `cargo test --release offline::tests::offline_proof_roundtrip -- --ignored` in `quantus_sdk/rust`. Build the native bridge with `cargo build --release` there before running `flutter test test/zk_message_test.dart test/zk_native_test.dart` in `quantus_sdk`.

**First device test** — start with 800 bytes per frame for proofs only. The longest measured response frame was 1,670 characters. One cycle takes 19 seconds at 10 fps, with repeat cycles for missed frames. At 600 bytes the reply takes 253 frames. Keep the existing limits, validate actual encoded sizes and restrict the tuning range per payload. Measure QR rendering, decoding and lost frames on target devices. The current renderer prepares all QR matrices up front and the scan accumulator rechecks previously seen frames. Profile both. If dense QR is unreliable, test explicitly numbered, request-bound pages with a whole-response digest at lower density before choosing a production format.

## 4. Implementation sequence and acceptance

1. **Prove feasibility on phones first.** Round-trip the real fixture between iOS and Android, then generate and verify one- and seven-input private batches entirely offline on cold. Measure time, peak memory, cold start, sustained scanning and cancellation. The chain build estimates roughly 1.5 GB peak for the seven-slot circuit. Padding still applies with one input.
2. **Separate preparation, proving and submission in the SDK.** Extract immutable, secret-free request types and one strict codec. Share validation and payout calculations with local sends. Add tested Rust operations for sealed export, nullifier sync, proving and private-batch verification. Keep secret derivation and intermediate proofs inside Rust. Preserve the software wallet and miner flows.
3. **Add cold-backed encrypted accounts.** Separate custody from account type. Adapt [encrypted discovery and pending state](../../quantus_sdk/lib/src/services/encrypted_account_service.dart) to read addresses and nullifiers from either local derivation or the viewing package. Make receive address-only. Update mobile import, wallet grouping, backup reminders, history, balance, refill and removal. Keep seed and rewards-preimage actions unavailable for cold-backed accounts on mobile.
4. **Connect review and submission.** Extend the cold scanner and the [shared send controller](../../wallet_core/lib/providers/encrypted_send_provider.dart) with explicit request, review, proving, scan, verification, pending and confirmed states. Keep cancellation and partial results visible. Log every failure with a redacted reason and stop the affected operation.
5. **Exercise complete flows.** Compare against a software wallet using test vectors. Cover fully spent early addresses, both branches, skipped indices, exhaustion, repeated and split credits, indexer lag, mixed assets, recovery and interrupted syncs with thousands of miner credits. Test exact spends, change, rounding, multiple batches, reorgs and restarts. Reject mismatched accounts, counts, headers, paths, amounts, profiles, responses and extra exits. Check shuffled nullifiers and randomized padding. Confirm settlement and balances on a test chain with cold networking disabled. Regression-test normal Quantus and NEAR signing.
