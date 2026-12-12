# Performance baseline

Numbers are machine-dependent; use them as ratios and regression markers,
not absolute promises. Re-run with `bundle exec rake bench` and
`bundle exec rake bench:scale`, and append a dated section when a change
intentionally moves a number.

**Environment**: Ruby 4.0.10 (arm64-darwin25, Apple Silicon), macOS 25.6.0,
2026-12-12, benchmark-ips, allocs = median allocated objects per call
(GC.stat deltas, same methodology as the M3 baseline in docs/PLAN.md).

## Micro-benchmarks (`rake bench`)

| benchmark | ips | allocs/op |
|---|---|---|
| codec/borsh encode (sys transfer) | 1 521 660 | 5 |
| codec/borsh decode (sys transfer) | 1 540 930 | 5 |
| codec/shortvec encode 16383 | 1 994 714 | 3 |
| base58 encode (32-byte pubkey) | 54 714 | 249 |
| base58 decode+validate (pubkey) | 23 386 | 590 |
| on_curve? (32 bytes) | 31 158 | 135 |
| pda create (bump 250, 1 attempt) | 10 463 | 976 |
| pda find (ATA seeds, bump 250) | 2 108 | 4 647 |
| ata derive (cache miss) | 1 646 | 6 387 |
| ata derive (cache hit) | 2 021 642 | 1 |
| instructions/system transfer | 10 109 | 1 278 |
| instructions/token2022 transfer_checked | 4 764 | 2 935 |
| message/legacy compile+serialize | 3 828 | 3 193 |
| transaction sign (1 sig) | 2 306 | 5 321 |
| transaction verify_signatures | 3 559 | 2 456 |
| parser/parse_block multihop (1 tx) | 51 767 | 81 |
| parser/parse_transaction raydium | 15 745 | 240 |
| classifier -32007 skipped | 1 698 219 | 5 |

## Scaling (`rake bench:scale`)

parse_block over synthetic legacy blocks (1 system transfer per tx) is
linear: 0.023 ms @ 1 tx → 2.262 ms @ 100 tx, ~90 allocs/tx steady.
Message serialize: 0.122 ms @ 1 instruction → 0.175 ms @ 20 (2 278 allocs).

## Known hotspots (optimization candidates, in order of measured cost)

1. **base58 codec** — encode 249 allocs, decode 590 allocs per pubkey:
   bigint divmod loops with per-digit string `prepend`. hottest non-crypto
   primitive; every PDA/ATA derivation encodes several pubkeys.
2. **PDA/ATA derivation** — find costs 6 SHA256 + 6 on-curve checks when
   the bump descends (bump 250 → 4 647 allocs). Owners should cache ATAs
   (`cache:` parameter); measured payoff: 1 646 ips miss vs 2 021 642 ips
   hit (~1200×).
3. **on_curve?** — 135 allocs per call, pure-Ruby Edwards25519
   decompression; dominated by bigint arithmetic. A native binding would
   cut this, at the cost of the zero-native-dependency design.
4. **Parser** is cheap by design (81 allocs for the golden block) and
   linear in transactions; balance reconciliation adds one pass per
   transaction.

Honest boundaries: single-transaction micro numbers; scanning throughput
depends on host transport and caching far more than on the parser. Do not
chase allocations below the guard requirements (docs/ARCHITECTURE.md §7.7
input safety always wins).
