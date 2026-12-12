# solana-wire

Ruby Solana wire-format toolkit: Borsh codec, instruction builders
(System / SPL Token / Token-2022 / ATA), legacy and versioned message
serialization, Ed25519 signing helpers, and a strict block/transaction
parser validated against real-mainnet golden fixtures.

**Status: 0.1.0 — all in-repo milestone layers are implemented and
verified (codec, addresses, instructions, messages/transactions/signing,
parser, RPC transport/client). Host cutover (exchequer / caishenye
adapters) is documented in docs/PLAN.md M5 and pending on the host
repositories.** See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the
target design and [docs/PLAN.md](docs/PLAN.md) for the milestone plan.

Extracted from production use (multi-chain middleware serving Solana
scanning and outbound transfers since 2026); the parser layer fills a gap
in the Ruby Solana ecosystem — existing gems are transaction-centric and
none provide block-scan parsing with Token-2022 and skipped-slot handling.

## Usage (M4 adapter interfaces)

The gem ships no global state: hosts inject what they need.

```ruby
require "solana/wire"

# Transport: JSON-RPC over Net::HTTP; replaceable for hosts that already
# have their own rate limiting / failover. request returns the unwrapped
# `result` (nil is a valid result). Logs are sanitized (no userinfo, no
# query strings, no bodies); proxy ENV is ignored.
transport = Solana::Wire::Transport::NetHttp.new(
  "https://api.mainnet-beta.solana.com",
  timeout: 30, deadline: 60, max_attempts: 3,
  clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, # injectable
  sleeper: ->(s) { sleep(s) },                                   # injectable
  logger: my_logger                                              # #debug/#info/#warn
)

# RPC::Client: read-only methods; explicitly idempotent, so 429/5xx and
# connection errors retry within the deadline - non-idempotent requests
# never retry. Nulls map to typed errors; only a real -32007 on getBlock
# becomes SkippedSlot (slot from your request, never from the message).
client = Solana::Wire::RPC::Client.new(transport, commitment: "confirmed")

# Full-block reads default to maxSupportedTransactionVersion 1; an omitted
# or 0 read upgrades to 1 exactly once when the node reports version
# unsupported. Version-1 requests are never retried.
result = client.get_block(slot)                # => jsonParsed result Hash
tx = client.get_transaction(signature)         # nil => NotFound raised

# Pure classification (no network) when you already hold an error envelope:
error = Solana::Wire::RPC::ErrorClassifier.call(
  {"code" => -32_007, "message" => "Slot ... was skipped"},
  context: {method: "getBlock", slot: slot}
)
error.class # => Solana::Wire::RPC::SkippedSlot (does NOT authorize slot advancement)

# Parsing: value context is prefetched by the host (mints with decimals and
# Token-2022 extension metadata). strict parsing raises on any attributed
# error; only complete? results may be posted by hosts.
ctx = Solana::Wire::Parser::Context.new(slot: slot, commitment: "confirmed", mints: mints)
parsed = Solana::Wire::Parser.parse_block(result, context: ctx, strict: true)
parsed.transfers
parsed.complete? # => true

# Caching: derive ATAs with a host cache responding to fetch(key) { } -
# the key carries a layout version plus (owner, token_program_id, mint,
# ata_program_id), so Token and Token-2022 never collide.
Solana::Wire::Addresses::Ata.associated_token_address(
  owner:, mint:, token_program_id:, cache: rails_cache
)
```

## Performance

Benchmarks live in `benchmark/` (`bundle exec rake bench` for
benchmark-ips micro-benchmarks, `rake bench:scale` for scaling tables);
the committed baseline with the measured environment is
[benchmark/BASELINE.md](benchmark/BASELINE.md). Reference numbers
(Ruby 4.0.10, arm64-darwin25 — treat as ratios, not absolutes):

- codec: Borsh encode/decode ~1.5M ips (5 allocs/op), ShortVec ~2M ips
- parser: golden multi-hop block ~52k ips / 81 allocs; linear in
  transactions (~90 allocs/tx), 100-tx block parses in 2.3 ms
- ATA derivation is the known hotspot (~1.6k ips, 6.4k allocs on a cache
  miss); hosts should pass a `cache:` (fetch(key) { }) — measured ~1200×
  hit payoff (2M ips, 1 alloc)
- base58 is the hottest pure primitive (decode 590 allocs/pubkey)

## License

MIT — see [LICENSE](LICENSE).
