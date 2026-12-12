# frozen_string_literal: true

# Shared helpers for the benchmark suite: allocation accounting and
# deterministic fixtures. Measurement scripts require this file first.

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "solana/wire"
require "json"

module BenchHelpers
  module_function

  FIXTURES = File.expand_path("../fixtures", __dir__)

  W = Solana::Wire

  WALLET = "G9CeFrCQCnubRmL5a4a8zAeP8cxYwZsCdfsXmiBhqYvc"
  PAYER = "3QSDm8eWYfg93xh9AXJdXUkSx2GinX7dJeELVc6qxyQF"
  DEST = "DHJojAJXP8rHHtBiu5fxpbnjPg5dD8dZGj5N5UwLuEQ7"
  WSOL_MINT = "So11111111111111111111111111111111111111112"
  PUMP_MINT = "9vHizhLqqpTEhVduy12qL6goNMa4GDguLhhiiDKRpump"
  WALLET_WSOL_ATA = "4KSuoaaFX75CeKpf3EdkoCDWpPhRxkWBXVnnbDXVKpW9"
  WALLET_PUMP_ATA = "5QqxM7DABRnMPzbPdkErTJyHZPm9Ak1NMR9pKXMWud9q"
  SYSTEM = "11111111111111111111111111111111"
  TOKEN = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
  TOKEN_2022 = "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"
  BLOCKHASH = "FvPenPKWHJ5KoLZY5Y6rNB8ZpgLeDgUSMGz5MvtNvcdS"

  # Median allocated objects per single call (GC.stat deltas). The block
  # must be self-contained: any setup belongs outside.
  def allocations_per_call(runs: 50)
    yield # warmup
    GC.start
    samples = Array.new(runs) do
      before = GC.stat(:total_allocated_objects)
      yield
      GC.stat(:total_allocated_objects) - before
    end
    samples.sort![runs / 2]
  end

  def load_fixture(name)
    JSON.parse(File.read(File.join(FIXTURES, name)))
  end

  def multihop_block
    load_fixture("getBlock_473995108_multi_hop.json").fetch("result")
  end

  def raydium_transaction
    load_fixture("getTransaction_raydium_swap.json").fetch("result")
  end

  def parse_context(slot: 473_995_108)
    W::Parser::Context.new(slot: slot, commitment: "confirmed", mints: {})
  end

  # Deterministic synthetic block: n transactions of system transfers.
  def synthetic_block(n)
    signers = Array.new(n) { |i| Solana::Wire::Signing::Key.from_seed([i].pack("C") * 32) }
    transactions = signers.map do |key|
      ix = W::Instructions::System.transfer(from: key.public_key_base58,
                                            to: WALLET_PUMP_ATA, lamports: 1000)
      {
        "version" => "legacy",
        "transaction" => {
          "signatures" => ["3Uu7oNUyG8yjDLUJJWwzj6mkntjnu57ZUvKWcjt6HMvgCxCZZxhURwd3azvgWvUoMBvm7R1MYZV5tmVc6sFCscuM"],
          "message" => {
            "accountKeys" => [
              {"pubkey" => key.public_key_base58, "signer" => true, "writable" => true, "source" => "transaction"},
              {"pubkey" => WALLET_PUMP_ATA, "signer" => false, "writable" => true, "source" => "transaction"},
              {"pubkey" => SYSTEM, "signer" => false, "writable" => false, "source" => "transaction"}
            ],
            "instructions" => [ix_data(ix, key.public_key_base58, WALLET_PUMP_ATA)],
            "recentBlockhash" => BLOCKHASH,
            "addressTableLookups" => []
          }
        },
        "meta" => meta_for
      }
    end
    {"parentSlot" => 473_995_107, "blockTime" => 1_796_777_533, "transactions" => transactions}
  end

  def ix_data(ix, source, destination)
    {"program" => "system", "programId" => ix.program_id, "stackHeight" => 1,
     "parsed" => {"type" => "transfer",
                  "info" => {"source" => source, "destination" => destination,
                             "lamports" => 1000}}}
  end

  def meta_for
    # balances cover the full key list: payer, destination, system program
    {"err" => nil, "fee" => 5000, "innerInstructions" => [], "logMessages" => [],
     "preBalances" => [1_000_000, 50_000, 1], "postBalances" => [994_500, 55_500, 1],
     "preTokenBalances" => [], "postTokenBalances" => [], "rewards" => nil,
     "status" => {"Ok" => nil}}
  end
end
