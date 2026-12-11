# solana-wire

Ruby Solana wire-format toolkit: Borsh codec, instruction builders
(System / SPL Token / Token-2022 / ATA), legacy and versioned message
serialization, Ed25519 signing helpers, and a strict block/transaction
parser validated against real-mainnet golden fixtures.

**Status: M0 baseline — no functional layers implemented yet, do not use
in production.** See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the
target design and [docs/PLAN.md](docs/PLAN.md) for the milestone plan.

Extracted from production use (multi-chain middleware serving Solana
scanning and outbound transfers since 2026); the parser layer fills a gap
in the Ruby Solana ecosystem — existing gems are transaction-centric and
none provide block-scan parsing with Token-2022 and skipped-slot handling.

## License

MIT — see [LICENSE](LICENSE).
