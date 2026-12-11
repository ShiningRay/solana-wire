# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::RPC::ErrorClassifier do
  let(:get_block_context) { { method: "getBlock", slot: 473_995_204 } }

  it "maps -32007 on getBlock to SkippedSlot with the requested slot" do
    error = { "code" => -32_007, "message" => "Slot 473995204 was skipped, or missing due to ledger jump" }

    classified = described_class.call(error, context: get_block_context)

    aggregate_failures do
      expect(classified).to be_a(Solana::Wire::RPC::SkippedSlot)
      expect(classified.slot).to eq(473_995_204)
      expect(classified.reason).to eq(:skipped_or_missing)
    end
  end

  it "never parses the slot out of the message" do
    error = { "code" => -32_007, "message" => "Slot 999 was skipped, or missing due to ledger jump" }

    classified = described_class.call(error, context: get_block_context)
    expect(classified.slot).to eq(473_995_204) # from context, not message
  end

  it "refuses -32007 without getBlock request context" do
    aggregate_failures do
      expect { described_class.call({ "code" => -32_007, "message" => "x" }, context: {}) }
        .to raise_error(described_class::MissingContext, /method/)
      expect { described_class.call({ "code" => -32_007, "message" => "x" }, context: { method: "getBlock" }) }
        .to raise_error(described_class::MissingContext, /slot/)
      expect do
        described_class.call({ "code" => -32_007, "message" => "x" }, context: { method: "getBalance", slot: 1 })
      end
        .to raise_error(described_class::MissingContext, /not a skipped slot/)
    end
  end

  it "classifies explicit transaction-version-not-supported on reads" do
    error = { "code" => -32_000, "message" => "Transaction version not supported" }

    classified = described_class.call(error, context: { method: "getTransaction", slot: nil })

    expect(classified).to be_a(Solana::Wire::RPC::VersionUnsupported)
  end

  it "classifies block unavailability / pruned history on getBlock" do
    error = { "code" => -32_000, "message" => "Block not available for requested slot" }

    classified = described_class.call(error, context: get_block_context)

    expect(classified).to be_a(Solana::Wire::RPC::BlockUnavailable)
  end

  it "keeps plain RPC errors with code, message and data" do
    error = { "code" => -32_601, "message" => "Invalid param", "data" => { "x" => 1 } }

    classified = described_class.call(error, context: get_block_context)

    aggregate_failures do
      expect(classified).to be_a(Solana::Wire::RPC::CallError)
      expect(classified.code).to eq(-32_601)
      expect(classified.rpc_message).to eq("Invalid param")
      expect(classified.data).to eq({ "x" => 1 })
    end
  end

  it "does not classify version patterns outside read methods" do
    error = { "code" => -32_000, "message" => "Transaction version not supported" }

    classified = described_class.call(error, context: { method: "getBalance" })

    expect(classified).to be_a(Solana::Wire::RPC::CallError)
  end

  it "validates input shapes" do
    aggregate_failures do
      expect { described_class.call("boom", context: get_block_context) }
        .to raise_error(Solana::Wire::InvalidInput)
      expect { described_class.call({ "code" => -1, "message" => "" }, context: nil) }
        .to raise_error(Solana::Wire::InvalidInput)
    end
  end
end
