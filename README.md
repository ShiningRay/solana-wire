# solana-wire

Ruby Solana wire-format toolkit: Borsh codec, instruction builders
(System / SPL Token / Token-2022 / ATA), legacy and versioned message
serialization, Ed25519 signing helpers, and a strict block/transaction
parser validated against real-mainnet golden fixtures.

**Status: M2 — Borsh codec, address derivation, instruction builders,
compact-u16, legacy/v0 message compilation, transaction assembly with
Ed25519 signing (verified against a real dual-signature v0 mainnet
transaction) are implemented. The block parser (M3) and transport (M4) are
not implemented yet; do not use in production.** See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the
target design and [docs/PLAN.md](docs/PLAN.md) for the milestone plan.

Extracted from production use (multi-chain middleware serving Solana
scanning and outbound transfers since 2026); the parser layer fills a gap
in the Ruby Solana ecosystem — existing gems are transaction-centric and
none provide block-scan parsing with Token-2022 and skipped-slot handling.

## License

MIT — see [LICENSE](LICENSE).
