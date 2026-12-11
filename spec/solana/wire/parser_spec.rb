# frozen_string_literal: true

require "json"
require "yaml"
require "solana/wire"

RSpec.describe Solana::Wire::Parser do
  let(:fixtures_dir) { File.expand_path("../../../fixtures", __dir__) }

  def load_fixture(name)
    JSON.parse(File.read(File.join(fixtures_dir, name)))
  end

  def context(slot: 473_995_108, commitment: "confirmed", mints: {})
    Solana::Wire::Parser::Context.new(slot: slot, commitment: commitment, mints: mints)
  end

  describe "golden multi-hop block" do
    let(:fixture) { load_fixture("getBlock_473995108_multi_hop.json") }
    let(:expected) { YAML.load_file(File.join(fixtures_dir, "expected/getBlock_473995108_multi_hop.yml")) }

    it "reproduces the hand-confirmed transfers exactly" do
      result = described_class.parse_block(fixture["result"], context: context, strict: true)

      expect(result.transfers.map(&:to_h)).to eq(
        expected.fetch("transfers").map do |raw|
          {
            slot: raw.fetch("slot"),
            signature: raw.fetch("signature"),
            transaction_index: raw.fetch("transaction_index"),
            instruction_path: raw.fetch("instruction_path"),
            event_sequence: raw.fetch("event_sequence"),
            event_id: raw.fetch("event_id"),
            asset: raw.fetch("asset"),
            program_id: raw.fetch("program_id"),
            token_program_id: raw.fetch("token_program_id"),
            transfer_kind: raw.fetch("transfer_kind").to_sym,
            source: raw.fetch("source"),
            destination: raw.fetch("destination"),
            source_owner: raw.fetch("source_owner"),
            destination_owner: raw.fetch("destination_owner"),
            amount: raw.fetch("amount"),
            decimals: raw.fetch("decimals")
          }
        end
      )
      expect(result.complete?).to be(true)
      expect(result.events).to be_empty
      expect(result.issues).to be_empty
    end
  end

  describe "input boundary" do
    let(:raw_fixture) { load_fixture("getTransaction.json") }

    it "refuses raw json transaction-level encoding with UnsupportedEncoding" do
      # the fixture is result-only raw json; wrap as a block entry for validation
      expect { described_class.parse_transaction(raw_fixture, context: context(slot: 1)) }
        .to raise_error(Solana::Wire::UnsupportedEncoding, /jsonParsed/)
    end

    it "refuses envelopes and non-Hash results" do
      aggregate_failures do
        expect do
          described_class.parse_block({ "jsonrpc" => "2.0", "id" => 1, "transactions" => [] }, context: context)
        end
          .to raise_error(Solana::Wire::InvalidInput, /envelope/)
        expect { described_class.parse_block(nil, context: context) }
          .to raise_error(Solana::Wire::InvalidInput)
        expect { described_class.parse_transaction("tx", context: context) }
          .to raise_error(Solana::Wire::InvalidInput)
      end
    end

    it "refuses versions outside the read matrix without guessing" do
      fixture = load_fixture("v0_matrix_unknown_version_transaction.json")

      expect { described_class.parse_transaction(fixture, context: context(slot: 7)) }
        .to raise_error(Solana::Wire::UnsupportedVersion, /7/)
    end
  end

  describe "version matrix" do
    it "parses legacy, v0 empty-ALT, v1 and mixed-version blocks" do
      aggregate_failures do
        legacy = described_class.parse_block(load_fixture("v0_matrix_legacy_block.json"), context: context(slot: 1),
                                                                                          strict: true)
        expect(legacy.transfers.map(&:amount)).to eq([10_000])

        empty_alt = described_class.parse_block(load_fixture("v0_matrix_empty_alt_block.json"),
                                                context: context(slot: 2), strict: true)
        expect(empty_alt.transfers.map(&:amount)).to eq([20_000])

        v1 = described_class.parse_transaction(load_fixture("v1_matrix_transaction.json"), context: context(slot: 42),
                                                                                           strict: true)
        expect(v1.transfers.map(&:amount)).to eq([30_000])

        mixed = described_class.parse_block(load_fixture("v0_matrix_mixed_versions_block.json"),
                                            context: context(slot: 3), strict: true)
        expect(mixed.transfers.map(&:amount)).to eq([1, 2, 3])
        expect(mixed.complete?).to be(true)
      end
    end

    it "parses v0 with non-empty ALT lookups and loadedAddresses" do
      fixture = load_fixture("v0_matrix_nonempty_alt_transaction.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 20, mints: {}), strict: true)

      transfer = result.transfers.first
      aggregate_failures do
        expect(transfer.amount).to eq(12_345)
        expect(transfer.asset).to eq("So11111111111111111111111111111111111111112")
        expect(transfer.decimals).to eq(9)
        expect(transfer.source_owner).to eq("3QSDm8eWYfg93xh9AXJdXUkSx2GinX7dJeELVc6qxyQF")
        expect(result.complete?).to be(true)
      end
    end
  end

  describe "transaction results" do
    it "emits nothing for failed transactions" do
      fixture = load_fixture("tx_result_failed_transaction.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 43), strict: true)

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.events).to be_empty
        expect(result.issues).to be_empty
        expect(result.complete?).to be(true)
      end
    end

    it "keeps fee-only transactions clean without inventing transfers" do
      fixture = load_fixture("tx_result_fee_only.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 44), strict: true)

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.complete?).to be(true)
      end
    end

    it "flags closeAccount/wSOL rent as unattributable balance (fail-closed)" do
      fixture = load_fixture("tx_result_close_account_wsol.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 45), strict: false)

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.issues.map(&:code)).to eq(%i[unknown_layout unattributable_balance unattributable_balance])
        expect(result.events.map(&:kind)).to eq(%i[unattributed_balance_change unattributed_balance_change])
        expect(result.complete?).to be(false)
        expect { described_class.parse_transaction(fixture, context: context(slot: 45), strict: true) }
          .to raise_error(Solana::Wire::ParseError)
      end
    end
  end

  describe "system/spl semantics" do
    it "resolves plain SPL transfer mints from the response token balances" do
      fixture = load_fixture("spl_plain_transfer_resolved.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 46), strict: true)

      transfer = result.transfers.first
      aggregate_failures do
        expect(transfer.asset).to eq("So11111111111111111111111111111111111111112")
        expect(transfer.amount).to eq(777)
        expect(transfer.decimals).to eq(9)
        expect(transfer.source_owner).to eq("3QSDm8eWYfg93xh9AXJdXUkSx2GinX7dJeELVc6qxyQF")
        expect(transfer.transfer_kind).to eq(:transfer)
      end
    end

    it "terminates zero-diff send-and-return without residue issues" do
      fixture = load_fixture("spl_zero_diff_pairing.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 47), strict: true)

      aggregate_failures do
        expect(result.transfers.map(&:amount)).to eq([1_000, 1_000])
        expect(result.issues).to be_empty
        expect(result.complete?).to be(true)
      end
    end

    it "keeps same-account multi-hop transfers per instruction, never netted" do
      fixture = load_fixture("spl_same_account_multihop.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 48), strict: true)

      amounts = result.transfers.map(&:amount)
      expect(amounts).to eq([100, 100]) # both legs kept, no netting
      expect(result.transfers.map(&:instruction_path)).to eq([[0], [1]])
    end
  end

  describe "numeric and malformed inputs" do
    it "preserves 2^53+1 and u64::MAX as Integers" do
      expected = YAML.load_file(File.join(fixtures_dir, "expected/numeric_edge_expected.yml"))

      big = described_class.parse_transaction(load_fixture("numeric_edge_2pow53_plus1.json"),
                                              context: context(slot: 49), strict: true)
      max = described_class.parse_transaction(load_fixture("numeric_edge_u64_max.json"),
                                              context: context(slot: 50), strict: true)

      aggregate_failures do
        expect(big.transfers.first.amount).to eq(expected.fetch("2pow53_plus1").fetch("amount"))
        expect(big.transfers.first.amount).to be_a(Integer)
        expect(max.transfers.first.amount).to eq(expected.fetch("u64_max").fetch("amount"))
      end
    end

    it "keeps zero-amount transfers without breaking reconciliation" do
      fixture = load_fixture("numeric_edge_zero.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 51), strict: true)

      aggregate_failures do
        expect(result.transfers.first.amount).to eq(0)
        expect(result.complete?).to be(true)
      end
    end

    it "rejects Float amounts with unparseable_amount and no Transfer" do
      fixture = load_fixture("numeric_edge_float_amount.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 52), strict: false)
      expected = YAML.load_file(File.join(fixtures_dir, "expected/numeric_edge_expected.yml"))

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.issues.map(&:code).map(&:to_s).tally)
          .to eq(expected.fetch("float").fetch("issue_codes").tally)
        expect { described_class.parse_transaction(fixture, context: context(slot: 52), strict: true) }
          .to raise_error(Solana::Wire::ParseError, /unparseable_amount/)
      end
    end

    it "survives corrupted uiAmount because raw amounts are read instead" do
      fixture = load_fixture("numeric_edge_corrupted_uiAmount.json")
      result = described_class.parse_transaction(fixture, context: context(slot: 53), strict: true)
      expected = YAML.load_file(File.join(fixtures_dir, "expected/numeric_edge_expected.yml"))

      transfer = result.transfers.first
      aggregate_failures do
        expect(transfer.amount).to eq(expected.fetch("corrupted_uiAmount").fetch("amount"))
        expect(transfer.decimals).to eq(expected.fetch("corrupted_uiAmount").fetch("decimals"))
        expect(result.complete?).to be(true)
      end
    end
  end

  describe "token-2022 extension policy at parse time" do
    let(:slot) { 54 }
    let(:mint) { "So11111111111111111111111111111111111111112" }

    def parse_with_extensions(extensions)
      fixture = load_fixture("token2022_safe_extensions.json")
      mints = { mint => { decimals: 6, extensions: extensions } }
      described_class.parse_transaction(fixture, context: context(slot: slot, mints: mints), strict: false)
    end

    it "accepts mints with only known-safe extensions" do
      result = parse_with_extensions(%w[immutable_owner memo_transfer token_metadata])

      aggregate_failures do
        expect(result.transfers.first.amount).to eq(42)
        expect(result.complete?).to be(true)
      end
    end

    it "rejects value-semantic extensions as error issues" do
      result = parse_with_extensions(["transfer_fee_config"])

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.issues.map(&:code)).to eq([:value_semantic_extension])
        expect(result.complete?).to be(false)
      end
    end

    it "rejects unknown extensions by default" do
      result = parse_with_extensions(["brand_new_extension"])

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.issues.map(&:code)).to eq([:unknown_extension])
      end
    end

    it "rejects transfer_checked without prefetched mint metadata" do
      fixture = load_fixture("token2022_missing_mint_context.json")
      result = described_class.parse_transaction(fixture, context: context(slot: slot, mints: {}), strict: false)

      aggregate_failures do
        expect(result.transfers).to be_empty
        expect(result.issues.map(&:code)).to eq([:missing_context])
        expect { described_class.parse_transaction(fixture, context: context(slot: slot, mints: {}), strict: true) }
          .to raise_error(Solana::Wire::ParseError, /missing_context/)
      end
    end
  end

  describe "raydium fixture (fail-closed observation)" do
    let(:fixture) { load_fixture("getTransaction_raydium_swap.json") }

    def parse
      tx = fixture["result"]
      described_class.parse_transaction(tx, context: context(slot: tx["slot"]), strict: false)
    end

    it "keeps attributed transfers while flagging unmodelled semantics" do
      result = parse

      # the attributed legs: inner CPI token transfer + system transfer
      amounts = result.transfers.map(&:amount)
      expect(amounts).to contain_exactly(1_697_399, 990_000)
    end

    it "never fails merely because a third-party program is unknown" do
      result = parse

      unknown = result.issues.find { |issue| issue.code == :unknown_program }
      aggregate_failures do
        expect(unknown.program_id).to eq("675kPX9MHTjS2zt1qfr1NYHuzeLXfQM9H24wFSUt1Mp8")
        expect(unknown.level).to eq(:info)
      end
    end

    it "reports unmodelled funding-program semantics as error issues" do
      result = parse

      codes = result.issues.map(&:code)
      aggregate_failures do
        expect(codes).to include(:unknown_layout, :unattributable_balance, :missing_context)
        expect(result.complete?).to be(false)
        expect do
          described_class.parse_transaction(fixture["result"], context: context(slot: fixture["result"]["slot"]),
                                                               strict: true)
        end
          .to raise_error(Solana::Wire::ParseError)
      end
    end
  end

  describe "purity" do
    it "does not mutate its input and is deterministic across repeated calls" do
      fixture = load_fixture("getBlock_473995108_multi_hop.json")
      original_json = JSON.generate(fixture["result"])

      first = described_class.parse_block(fixture["result"], context: context, strict: false)
      second = described_class.parse_block(fixture["result"], context: context, strict: false)

      expect(first.to_h).to eq(second.to_h)
      expect(first.transfers.length).to eq(2)
      expect(JSON.generate(fixture["result"])).to eq(original_json)
    end
  end
end
