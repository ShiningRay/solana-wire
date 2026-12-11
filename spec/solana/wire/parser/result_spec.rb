# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Parser do
  describe ".derive_event_id" do
    let(:signature) do
      "3Uu7oNUyG8yjDLUJJWwzj6mkntjnu57ZUvKWcjt6HMvgCxCZZxhURwd3azvgWvUoMBvm7R1MYZV5tmVc6sFCscuM"
    end

    it "derives the documented golden values (sw1:sig:path:seq sha256)" do
      expect(described_class.derive_event_id(signature: signature, instruction_path: [1], event_sequence: 1))
        .to eq("00a5c97bad22c220578d2ef72b0865105c893cb0caf39186f03c91a13a62d8f7")
      expect(described_class.derive_event_id(signature: signature, instruction_path: [2], event_sequence: 2))
        .to eq("75a2095bdc4ef1855b6ea627dd97ffb2e683ccdf2003acdf84dcacdbc0501be6")
    end

    it "is stable across repeated calls and sensitive to path/sequence" do
      a = described_class.derive_event_id(signature: "SIG", instruction_path: [0, 1], event_sequence: 3)
      b = described_class.derive_event_id(signature: "SIG", instruction_path: [0, 1], event_sequence: 3)
      c = described_class.derive_event_id(signature: "SIG", instruction_path: [0, 2], event_sequence: 3)
      d = described_class.derive_event_id(signature: "SIG", instruction_path: [0, 1], event_sequence: 4)

      expect(a).to eq(b)
      expect(a).not_to eq(c)
      expect(a).not_to eq(d)
    end

    it "rejects malformed attribution inputs" do
      expect { described_class.derive_event_id(signature: nil, instruction_path: [1], event_sequence: 1) }
        .to raise_error(ArgumentError)
      expect { described_class.derive_event_id(signature: "SIG", instruction_path: ["1"], event_sequence: 1) }
        .to raise_error(ArgumentError)
      expect { described_class.derive_event_id(signature: "SIG", instruction_path: [1], event_sequence: 0) }
        .to raise_error(ArgumentError)
    end
  end

  describe "Solana::Wire::Parser::ISSUE_CODES" do
    it "derives levels from a closed enum and only unknown_program is informational" do
      expect(Solana::Wire::Parser::ISSUE_CODES.fetch(:unknown_program)).to eq(:info)
      expect(Solana::Wire::Parser::ISSUE_CODES.values.count(:info)).to eq(1)
      expect(Solana::Wire::Parser::ISSUE_CODES.values - Solana::Wire::Parser::ISSUE_LEVELS)
        .to be_empty
    end
  end
end

RSpec.describe Solana::Wire::Parser::Issue do
  let(:base) do
    {
      code: :unknown_layout,
      slot: 473_995_108,
      signature: "SIG",
      transaction_index: 0,
      instruction_path: [3, 1],
      program_id: "PROGRAM",
      detail: "unknown transfer layout"
    }
  end

  it "keeps full attribution and derives its level from the code" do
    issue = described_class.new(**base)

    aggregate_failures do
      expect(issue.code).to eq(:unknown_layout)
      expect(issue.slot).to eq(473_995_108)
      expect(issue.signature).to eq("SIG")
      expect(issue.transaction_index).to eq(0)
      expect(issue.instruction_path).to eq([3, 1])
      expect(issue.program_id).to eq("PROGRAM")
      expect(issue.detail).to eq("unknown transfer layout")
      expect(issue.level).to eq(:error)
    end
  end

  it "freezes the instruction path" do
    expect(described_class.new(**base).instruction_path).to be_frozen
  end

  it "rejects unknown codes, non-integer slots and non-integer paths" do
    expect { described_class.new(**base, code: :made_up) }.to raise_error(ArgumentError, /issue code/)
    expect { described_class.new(**base, slot: "1") }.to raise_error(ArgumentError, /slot/)
    expect { described_class.new(**base, instruction_path: nil) }.to raise_error(ArgumentError, /path/)
  end

  it "marks unknown_program as info level" do
    issue = described_class.new(**base, code: :unknown_program, program_id: "SOMEDEX")
    expect(issue.level).to eq(:info)
  end
end

RSpec.describe Solana::Wire::Parser::Transfer do
  let(:attributes) do
    {
      slot: 473_995_108,
      signature: "SIG",
      transaction_index: 0,
      instruction_path: [1],
      event_sequence: 1,
      event_id: "00a5c97bad22c220578d2ef72b0865105c893cb0caf39186f03c91a13a62d8f7",
      asset: "SOL",
      program_id: "11111111111111111111111111111111",
      token_program_id: nil,
      transfer_kind: :transfer,
      source: "SOURCE",
      destination: "DEST",
      source_owner: "SOURCE",
      destination_owner: "DEST",
      amount: 19_796,
      decimals: 9
    }
  end

  it "holds raw-unit Integer amounts and frozen attribution" do
    transfer = described_class.new(**attributes)

    expect(transfer.amount).to eq(19_796)
    expect(transfer.amount).to be_a(Integer)
    expect(transfer.instruction_path).to be_frozen
    expect(transfer.transfer_kind).to eq(:transfer)
  end

  it "accepts transfer_checked and token assets with token program attribution" do
    transfer = described_class.new(
      **attributes,
      asset: "MINT1111111111111111111111111111111111111111",
      token_program_id: "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb",
      transfer_kind: :transfer_checked,
      decimals: 6
    )

    expect(transfer.transfer_kind).to eq(:transfer_checked)
    expect(transfer.token_program_id).to eq("TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb")
  end

  it "rejects Float and negative amounts" do
    expect { described_class.new(**attributes, amount: 19_796.0) }
      .to raise_error(ArgumentError, /Integer/)
    expect { described_class.new(**attributes, amount: -1) }
      .to raise_error(ArgumentError, /amount must be >= 0/)
  end

  it "rejects SOL with non-9 decimals and unknown transfer kinds" do
    expect { described_class.new(**attributes, decimals: 6) }
      .to raise_error(ArgumentError, /SOL decimals/)
    expect { described_class.new(**attributes, transfer_kind: :mint_to) }
      .to raise_error(ArgumentError, /transfer kind/)
  end

  it "rejects u64-overflowing token amounts only by contract shape, not range" do
    # Range enforcement against u64 happens at parse time against the wire
    # format; the contract itself only demands non-negative Integers.
    transfer = described_class.new(**attributes, amount: (2**64) - 1)
    expect(transfer.amount).to eq((2**64) - 1)
  end
end

RSpec.describe Solana::Wire::Parser::Event do
  let(:attributes) do
    {
      slot: 1,
      signature: "SIG",
      transaction_index: 0,
      instruction_path: [2, 0],
      event_sequence: 3,
      event_id: "abc",
      kind: :mint_to,
      program_id: "PROGRAM",
      token_program_id: nil,
      asset: "MINT1111111111111111111111111111111111111111",
      amount: 100,
      decimals: 6,
      payload: { authority: "AUTH" }
    }
  end

  it "keeps kind, optional amounts and frozen payload" do
    event = described_class.new(**attributes)

    aggregate_failures do
      expect(event.kind).to eq(:mint_to)
      expect(event.amount).to eq(100)
      expect(event.payload).to eq(authority: "AUTH")
      expect(event.payload).to be_frozen
      expect(event.instruction_path).to be_frozen
    end
  end

  it "allows nil amounts for events without value semantics" do
    event = described_class.new(**attributes, kind: :unattributed_balance_change, amount: nil, decimals: nil)
    expect(event.amount).to be_nil
  end

  it "rejects unknown kinds, Float amounts and non-Hash payloads" do
    expect { described_class.new(**attributes, kind: :swap) }.to raise_error(ArgumentError, /event kind/)
    expect { described_class.new(**attributes, amount: 1.5) }.to raise_error(ArgumentError, /Integer/)
    expect { described_class.new(**attributes, payload: nil) }.to raise_error(ArgumentError, /Hash/)
  end
end

RSpec.describe Solana::Wire::Parser::ParseResult do
  let(:issue) do
    Solana::Wire::Parser::Issue.new(
      code: :unattributable_balance,
      slot: 1,
      signature: "SIG",
      transaction_index: 0,
      instruction_path: [0],
      program_id: "PROGRAM"
    )
  end

  let(:info_issue) do
    Solana::Wire::Parser::Issue.new(
      code: :unknown_program,
      slot: 1,
      signature: "SIG",
      transaction_index: 0,
      instruction_path: [4],
      program_id: "SOMEDEX"
    )
  end

  def empty_result(**overrides)
    defaults = { slot: 1, commitment: "confirmed", transfers: [], events: [], issues: [] }
    described_class.new(**defaults, **overrides)
  end

  it "is complete without error issues, even with info issues" do
    expect(empty_result).to be_complete
    expect(empty_result(issues: [info_issue])).to be_complete
  end

  it "is incomplete with any error issue and exposes exactly the error issues" do
    result = empty_result(issues: [info_issue, issue])

    expect(result).not_to be_complete
    expect(result.error_issues).to eq([issue])
  end

  it "freezes its collections" do
    result = empty_result

    expect(result.transfers).to be_frozen
    expect(result.events).to be_frozen
    expect(result.issues).to be_frozen
  end

  it "validates member types" do
    expect { empty_result(commitment: nil) }.to raise_error(ArgumentError, /commitment/)
    expect { empty_result(transfers: [Object.new]) }.to raise_error(ArgumentError, /Transfer/)
    expect { empty_result(issues: [Object.new]) }.to raise_error(ArgumentError, /Issue/)
    expect { empty_result(slot: nil) }.to raise_error(ArgumentError, /slot/)
  end
end
