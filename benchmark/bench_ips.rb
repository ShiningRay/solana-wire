# frozen_string_literal: true

# Micro-benchmarks for the gem's hot paths (benchmark-ips).
#
#   bundle exec rake bench
#
# Absolute numbers vary by machine and Ruby build; compare locally against
# benchmark/BASELINE.md ratios, not across machines. Each case reports
# iterations/second plus median allocated objects per call (GC.stat deltas,
# same methodology as the M3 baseline in docs/PLAN.md §M3).

require_relative "helpers"
require "benchmark/ips"

W = BenchHelpers::W

MULTIHOP = BenchHelpers.multihop_block
# Minimal fetch(key) { } cache that computes once, models a warm host cache.
HIT_CACHE = Class.new do
  def initialize
    @store = {}
  end

  def fetch(key)
    @store.fetch(key) { @store[key] = yield }
  end
end.new
RAYDIUM = BenchHelpers.raydium_transaction
SIGNING_KEY = W::Signing::Key.from_seed("\x01" * 32)
PAYER_KEY = SIGNING_KEY.public_key_base58
SIGNED_TX = begin
  ix = W::Instructions::System.transfer(from: PAYER_KEY, to: BenchHelpers::WALLET_PUMP_ATA, lamports: 1_000)
  message = W::Message.legacy(payer: PAYER_KEY, instructions: [ix], recent_blockhash: BenchHelpers::BLOCKHASH)
  W::Transaction.new(message).sign(SIGNING_KEY)
end
SYS_TRANSFER_BYTES = W::Codec::Borsh.encode { |w| w.u32(2); w.u64(19_796) }
PUBKEY_BYTES = W::Addresses.pubkey_bytes(BenchHelpers::WALLET)
ATA_SEEDS = [
  W::Addresses.pubkey_bytes(BenchHelpers::WALLET),
  W::Addresses.pubkey_bytes(W::Addresses::TOKEN_PROGRAM_ID),
  W::Addresses.pubkey_bytes(BenchHelpers::WSOL_MINT)
].freeze
TOKEN_TRANSFER_PARAMS = {
  source: BenchHelpers::WALLET_WSOL_ATA, mint: BenchHelpers::WSOL_MINT,
  destination: BenchHelpers::WALLET_PUMP_ATA, authority: BenchHelpers::WALLET,
  amount: 1000, decimals: 6, mint_extensions: []
}.freeze

CASES = {
  "codec/borsh encode (sys transfer)" => -> { W::Codec::Borsh.encode { |w| w.u32(2); w.u64(19_796) } },
  "codec/borsh decode (sys transfer)" => -> { W::Codec::Borsh.decode(SYS_TRANSFER_BYTES) { |r| [r.u32, r.u64] } },
  "codec/shortvec encode 16383" => -> { W::Codec::ShortVec.encode(16_383) },
  "base58 encode (32-byte pubkey)" => -> { W::Addresses.base58_encode(PUBKEY_BYTES) },
  "base58 decode+validate (pubkey)" => -> { W::Addresses.pubkey_bytes(BenchHelpers::WALLET) },
  "on_curve? (32 bytes)" => -> { W::OnCurve.on_curve?(PUBKEY_BYTES) },
  "pda create (bump 250, 1 attempt)" => lambda {
    W::Addresses.create_program_address(
      seeds: ATA_SEEDS + [250.chr], program_id: W::Addresses::ASSOCIATED_TOKEN_PROGRAM_ID
    )
  },
  "pda find (ATA seeds, bump 250)" => lambda {
    W::Addresses.find_program_address(seeds: ATA_SEEDS.dup, program_id: W::Addresses::ASSOCIATED_TOKEN_PROGRAM_ID)
  },
  "ata derive (cache miss)" => -> {
    W::Addresses::Ata.associated_token_address(
      owner: BenchHelpers::WALLET, mint: BenchHelpers::WSOL_MINT
    )
  },
  "ata derive (cache hit)" => lambda {
    W::Addresses::Ata.associated_token_address(
      owner: BenchHelpers::WALLET, mint: BenchHelpers::WSOL_MINT, cache: HIT_CACHE
    )
  },
  "instructions/system transfer" => -> {
    W::Instructions::System.transfer(from: BenchHelpers::WALLET, to: BenchHelpers::WALLET_PUMP_ATA, lamports: 19_796)
  },
  "instructions/token2022 transfer_checked" => lambda {
    W::Instructions::Token2022.transfer_checked(**TOKEN_TRANSFER_PARAMS)
  },
  "message/legacy compile+serialize" => lambda {
    ix = W::Instructions::System.transfer(from: PAYER_KEY, to: BenchHelpers::WALLET_PUMP_ATA, lamports: 1_000)
    W::Message.legacy(payer: PAYER_KEY, instructions: [ix], recent_blockhash: BenchHelpers::BLOCKHASH).serialize
  },
  "transaction sign (1 sig)" => lambda {
    ix = W::Instructions::System.transfer(from: PAYER_KEY, to: BenchHelpers::WALLET_PUMP_ATA, lamports: 1_000)
    message = W::Message.legacy(payer: PAYER_KEY, instructions: [ix], recent_blockhash: BenchHelpers::BLOCKHASH)
    W::Transaction.new(message).sign(SIGNING_KEY).to_bytes
  },
  "transaction verify_signatures" => -> { SIGNED_TX.verify_signatures },
  "parser/parse_block multihop (1 tx)" => -> {
    W::Parser.parse_block(MULTIHOP, context: BenchHelpers.parse_context, strict: true)
  },
  "parser/parse_transaction raydium" => lambda {
    W::Parser.parse_transaction(RAYDIUM, context: BenchHelpers.parse_context(slot: RAYDIUM["slot"]))
  },
  "classifier -32007 skipped" => lambda {
    W::RPC::ErrorClassifier.call(
      {"code" => -32_007, "message" => "Slot was skipped"},
      context: {method: "getBlock", slot: 473_995_204}
    )
  }
}.freeze

results = CASES.map do |label, block|
  allocs = BenchHelpers.allocations_per_call { block.call }
  job = Benchmark.ips(quiet: true) { |x| x.report(label, &block) }
  ips = job.entries.first.stats.central_tendency
  [label, ips, allocs]
end

label_width = results.map { |label, *_| label.length }.max
puts format("%-#{label_width}s %12s %12s", "benchmark", "ips", "allocs/op")
puts "-" * (label_width + 26)
results.each do |label, ips, allocs|
  puts format("%-#{label_width}s %12.2f %12d", label, ips, allocs)
end
