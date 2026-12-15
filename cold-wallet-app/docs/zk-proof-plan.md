# Offline Proving for Encrypted Accounts

**Protocol v1 (cleanroom implementation)**

The cold wallet authorizes an encrypted payment by producing the complete Wormhole private-batch proof offline inside Rust’s sealed-key boundary. Mobile discovers deposits, checks spent status, prepares the witness request, verifies the returned Plonky2 proof against its pinned verifier, and broadcasts the unsigned `verifyPrivateBatch` extrinsic. No mnemonic, seed, or address secret leaves the cold device.

## User Flow

1. **Pair:** On cold, open the account switcher → **Encrypted account**, choose the network, start at index `0`, and share `20` or `200` receive + change addresses. On mobile, open **Add account → Encrypted cold wallet**, scan the viewing QR, and verify the fingerprint.
2. **Sync & mining:** Repeated deposits to the same address trigger a manual **Sync with cold wallet** QR round-trip (coalescing missing counts + 20 future counts, with a refill hint at ≤ 5 remaining, and optional 100-deposit preloading under **Frequent payouts**). Both branches advance together when extending address coverage.
3. **Send & resume:** Sending from a paired encrypted account prepares one batch per anchor block, persists the reservation before displaying the QR, verifies the cold proof on mobile, and broadcasts it. Interrupted batches stay reserved and can be resumed via **Resume payment** until settled or anchor expiry (4,096 blocks).

## Binary QR Wire Format (`QZKP` v1)

Reuses animated UR (`ur:quantus-sign-request`, max 256 frames, max 2,953 chars/frame, 200 KiB reconstructed cap). Dispatched by 4-byte ASCII magic `QZKP` ahead of JSON Quantus v1 / NEAR v2 decoders. All integers are little-endian.

### Common Prefix (102 bytes)

| Field | Bytes | Meaning |
| --- | ---: | --- |
| Magic, version, kind | 4 + 1 + 1 | `QZKP`, version `1`, kind `1..5` |
| Genesis hash | 32 | Network genesis hash |
| Account ID | 32 | Receive index 0 raw 32-byte account ID |
| Profile ID | 32 | BLAKE3 digest derived from circuit version, arity (7), asset (0), runtime `volumeFeeRateBps`, `payoutQuantum`, coin type (`189189189`), account (`0`) |

### Message Kinds

| Kind | Direction | Body Layout |
| --- | --- | --- |
| `1` View page | cold → mobile | `recv_start: u32`, `recv_count: u16`, `chg_start: u32`, `chg_count: u16` (equal specs, 1–200), then `(address[32] \|\| N(0)[32])` records |
| `2` Nullifier request | mobile → cold | `nonce[16]`, `range_count: u16` (1–64), sorted non-overlapping `(branch: u8, index: u32, first: u64, count: u16)` totaling ≤ 65,535 |
| `3` Nullifier reply | cold → mobile | `request_digest[32]`, `page: u16` (1-based), `pages: u16`, `values_on_page: u16` (≤ 2,000), then `N[32]` values in request order |
| `4` Prove request | mobile → cold | `nonce[16]`, `batch: u16`, `batches: u16`, `height: u32`, `hash[32]`, `parent[32]`, `state[32]`, `extrinsics[32]`, `zk_root[32]`, `digest_len: u16` (≤ 110), `digest[digest_len]`, `fee_bps: u32`, `recipient[32]`, `amount_quanta: u64`, `change_index: u32` (`0xffffffff` = none), `inputs: u8` (1–7), `depth: u8` (1–16), then `inputs` × `(branch: u8, index: u32, leaf[60], siblings[96 * depth])` |
| `5` Proof reply | cold → mobile | `request_digest[32]`, canonical Plonky2 private-batch proof bytes (sized and validated by `private_batch_common.bin`) |

## Key Storage & Security Properties

- **At-rest viewing book:** Mobile stores only a 32-byte random AEAD key per `(genesis, account)` in `FlutterSecureStorage` and writes the viewing book atomically (write-then-rename) to a ChaCha20-Poly1305 encrypted file in `ApplicationSupportDirectory` (AAD = `genesis:account`). The key and book are cached in memory for the session so periodic chain polling incurs zero secure-storage or disk I/O, and both are wiped on account disconnect and logout.
- **Sealed-key error fidelity:** Cold operations return typed `SealedKeyError` through `ColdKeyService` and `WalletController._use()`, preserving biometric cancellation and `WalletStatus.keyLost` recovery.
- **QR display:** Cold displays all ZK QRs through `UrQrPanel` (inheriting pause and live FPS/density tuning via `ColdSettings`, with an 800-byte fragment floor for ~151 KiB proof replies so they stay under the 256-frame UR limit).
