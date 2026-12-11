# Changelog

## 0.1.0 (2026-12-12)

First functional release. Ruby >= 4.0, runtime dependency: ed25519 (~> 1.4).

### Added

- **Codec** — `Codec::Borsh` (explicit little-endian writer/reader for
  u8..u64/i64, bool, pubkey, option, vec, string, fixed prefix) and
  `Codec::ShortVec` (Solana compact-u16, canonical-form enforced; 128 is
  `80 01`, not Borsh's `80 00 00 00`). Truncation, invalid tags, overflow,
  trailing bytes and pre-allocation length guards are typed errors.
- **Addresses** — canonical base58 with re-encode check; PDA
  create/find (`SHA256(seeds || bump || program || "ProgramDerivedAddress")`,
  bump 255->0, seed count/length validation, pure-Ruby Edwards25519
  on-curve test cross-checked against RFC 8032 and the ed25519 gem); ATA
  derivation for Token and Token-2022 with an injectable host cache keyed
  by (layout, owner, token_program_id, mint, ata_program_id).
- **Instructions** — fixed wire layouts for System transfer, SPL/Token-2022
  transfer and transfer_checked, ATA create/idempotent, ComputeBudget
  limit/price. Raw-unit Integer amounts only; Token-2022 extension policy
  separated from serialization (explicit metadata, value-semantic and
  unknown extensions denied by default).
- **Message/Transaction/Signing** — legacy and v0 compilation (payer-first
  static keys, OR-merged flags, caller-provided ALT lookups, 0x80 prefix),
  transaction assembly with the 1232-byte gate on the complete serialized
  transaction (1232 accepted, 1233 rejected), Ed25519 signing in signer
  order with standard verification. v1 construction refuses with
  UnsupportedVersion. Verified against a real dual-signature v0 mainnet
  transaction.
- **Parser** — result-only jsonParsed input (legacy/v0/v1 and mixed blocks),
  strict fail-closed semantics with fully attributed Issues
  (slot/signature/index/path/program), instruction-level transfers
  (never netted), per-account balance reconciliation (rent and unmodelled
  value moves become unattributable_balance issues + events, never guessed
  transfers), raw-unit Integer amounts immune to corrupted uiAmount,
  stable event ids (`sw1:sig:path:seq`), Token-2022 extension gate at
  parse time.
- **RPC** — pure `ErrorClassifier` (-32007+getBlock -> SkippedSlot with the
  requested slot; version-unsupported; block-unavailable; plain errors),
  `Transport::NetHttp` (typed errors, total deadline, max attempts,
  exponential backoff + jitter, Retry-After, injectable clock/sleeper/
  random/logger/http, sanitized logs, proxy ENV ignored) and `RPC::Client`
  (read-version matrix defaulting to maxSupportedTransactionVersion 1,
  single upgrade retry, null -> NotFound/BlockUnavailable).

### Verified against

- hand-confirmed golden block 473995108 (two system transfers,
  balance-reconciled, event ids pinned);
- real dual-signature v0 transaction (message rebuilt, both Ed25519
  signatures verified, 1198-byte wire form);
- chain-attested ATA known answers (bump 250/253);
- exchequer@4c89edd60391 byte differentials (codec/instruction/message
  layouts ALL MATCH) plus two documented old-implementation defects the
  differential surfaced (on-curve misjudgment in CurveFn; zero-diff
  balance-pairing infinite loop);
- isolated-install smokes per milestone (runtime deps only).

## 0.1.0.pre

M0 baseline:

- Gem skeleton with dual-platform CI (ubuntu + macOS, Ruby 4.0).
- docs/ARCHITECTURE.md and docs/PLAN.md (target design and milestones).
- Golden fixture inventory migrated from production use (exchequer);
  fixtures are checked in but not yet wired into specs (M3).
- No functional layers implemented yet — codec, instructions, messages,
  parser and transport land in M1–M4.
