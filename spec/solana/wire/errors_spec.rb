# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Error do
  it "is the base class of every gem error" do
    aggregate_failures do
      [
        Solana::Wire::InvalidInput,
        Solana::Wire::UnsupportedEncoding,
        Solana::Wire::UnsupportedVersion,
        Solana::Wire::InvalidResponse,
        Solana::Wire::ParseError,
        Solana::Wire::RPC::Error,
        Solana::Wire::RPC::NotFound,
        Solana::Wire::RPC::BlockUnavailable,
        Solana::Wire::RPC::SkippedSlot,
        Solana::Wire::RPC::VersionUnsupported,
        Solana::Wire::RPC::VersionCapabilityUnsupported,
        Solana::Wire::RPC::CallError
      ].each { |klass| expect(klass).to be < described_class }
    end
  end
end

RSpec.describe Solana::Wire::RPC::SkippedSlot do
  it "carries slot and the fixed skipped_or_missing reason" do
    error = described_class.new(slot: 473_995_204)

    expect(error.slot).to eq(473_995_204)
    expect(error.reason).to eq(:skipped_or_missing)
    expect(error.message).to include("473995204")
  end

  it "rejects unknown reasons and non-integer slots" do
    expect { described_class.new(slot: 1, reason: :guessed) }
      .to raise_error(ArgumentError, /reason/)
    expect { described_class.new(slot: "473995204") }
      .to raise_error(ArgumentError, /Integer/)
  end
end

RSpec.describe Solana::Wire::RPC::CallError do
  it "keeps code, message and data" do
    error = described_class.new(code: -32_000, message: "boom", data: { "x" => 1 })

    expect(error.code).to eq(-32_000)
    expect(error.rpc_message).to eq("boom")
    expect(error.data).to eq({ "x" => 1 })
    expect(error.message).to include("-32000").and include("boom")
  end

  it "rejects non-integer codes" do
    expect { described_class.new(code: "error", message: "boom") }
      .to raise_error(ArgumentError, /Integer/)
  end
end

RSpec.describe Solana::Wire::ParseError do
  it "carries attributed issues and names them in the message" do
    issue = Solana::Wire::Parser::Issue.new(
      code: :unknown_layout,
      slot: 1,
      signature: "SIG",
      transaction_index: 0,
      instruction_path: [2, 0],
      program_id: "PROGRAM"
    )
    error = described_class.new(issues: [issue])

    expect(error.issues).to eq([issue])
    expect(error.issues).to be_frozen
    expect(error.message).to include("unknown_layout")
    expect(error.message).to include("PROGRAM")
  end
end
