# frozen_string_literal: true

require "yaml"
require "json"
require "solana/wire"

# M0.1 executable fixture contract: the manifest and the golden expected
# files must stay consistent with the documented public API. Parser wiring
# itself lands in M3 (docs/PLAN.md).
RSpec.describe "fixtures/manifest.yml" do
  let(:fixtures_dir) { File.expand_path("../../fixtures", __dir__) }
  let(:manifest) { YAML.load_file(File.join(fixtures_dir, "manifest.yml")) }

  def expected_path(asset)
    File.join(fixtures_dir, asset.fetch("expected"))
  end

  it "has all declared asset files present" do
    manifest.fetch("assets").each do |asset|
      expect(File.exist?(File.join(fixtures_dir, asset.fetch("file")))).to be(true),
                                                                           "missing fixture file #{asset['file']}"
    end
  end

  it "declares role, rpc method and expected basis for every asset" do
    manifest.fetch("assets").each do |asset|
      expect(asset).to include("role", "expected_basis"),
                       "asset #{asset['file']} lacks role/expected_basis"
      expect(asset["role"]).to be_a(String)
    end
  end

  it "keeps reference-only assets out of the parser/classifier input paths" do
    manifest.fetch("assets").each do |asset|
      if asset["role"] == "reference_only"
        expect(asset).not_to include("rpc_method"),
                             "reference-only asset #{asset['file']} must not declare an RPC method"
      end
    end
  end

  describe "getBlock_473995108_multi_hop golden output" do
    let(:asset) { manifest.fetch("assets").find { |a| a["file"] == "getBlock_473995108_multi_hop.json" } }
    let(:expected) { YAML.load_file(expected_path(asset)) }

    it "exists with manual_review basis" do
      expect(File.exist?(expected_path(asset))).to be(true)
      expect(asset.fetch("expected_basis")).to eq("manual_review")
    end

    it "matches the parser contract value objects exactly" do
      transfers = expected.fetch("transfers").map do |raw|
        Solana::Wire::Parser::Transfer.new(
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
        )
      end

      expect(transfers.length).to eq(2)
      expect(expected.fetch("events")).to be_empty
      expect(expected.fetch("issues")).to be_empty
      expect(expected.fetch("complete")).to be(true)
    end

    it "derives event ids per the documented rule" do
      expected.fetch("transfers").each do |raw|
        derived = Solana::Wire::Parser.derive_event_id(
          signature: raw.fetch("signature"),
          instruction_path: raw.fetch("instruction_path"),
          event_sequence: raw.fetch("event_sequence")
        )
        expect(raw.fetch("event_id")).to eq(derived)
      end
    end

    it "agrees with the fixture's actual instruction values" do
      fixture = JSON.parse(File.read(File.join(fixtures_dir, asset.fetch("file"))))
      result = fixture.fetch("result")
      tx = result.fetch("transactions").fetch(0)
      instructions = tx.dig("transaction", "message", "instructions")

      expect(result.fetch("parentSlot")).to eq(473_995_107)
      expect(tx.fetch("version")).to eq("legacy")
      expect(tx.dig("meta", "err")).to be_nil
      expect(tx.dig("meta", "fee")).to eq(10_000)

      first = expected.fetch("transfers").fetch(0)
      ix1_info = instructions.fetch(1).dig("parsed", "info")
      expect(ix1_info).to eq(
        "source" => first.fetch("source"),
        "destination" => first.fetch("destination"),
        "lamports" => first.fetch("amount")
      )

      second = expected.fetch("transfers").fetch(1)
      ix2_info = instructions.fetch(2).dig("parsed", "info")
      expect(ix2_info).to eq(
        "source" => second.fetch("source"),
        "destination" => second.fetch("destination"),
        "lamports" => second.fetch("amount")
      )
    end

    it "reconciles amounts with pre/post balance deltas" do
      fixture = JSON.parse(File.read(File.join(fixtures_dir, asset.fetch("file"))))
      meta = fixture.dig("result", "transactions", 0, "meta")
      keys = fixture.dig("result", "transactions", 0, "transaction", "message", "accountKeys")
                    .map { |k| k.fetch("pubkey") }
      deltas = keys.each_with_index.to_h do |_, i|
        [keys[i], meta.fetch("postBalances")[i] - meta.fetch("preBalances")[i]]
      end

      fee = meta.fetch("fee")
      t1, t2 = expected.fetch("transfers")

      # senders lose amount (+ fee for the fee payer at index 0)
      expect(deltas.fetch(t1.fetch("source"))).to eq(-(t1.fetch("amount") + fee))
      expect(deltas.fetch(t2.fetch("source"))).to eq(-t2.fetch("amount"))
      # receivers gain exactly the amount
      expect(deltas.fetch(t1.fetch("destination"))).to eq(t1.fetch("amount"))
      expect(deltas.fetch(t2.fetch("destination"))).to eq(t2.fetch("amount"))
      # every non-program account is explained: no unattributed diff
      program_ids = %w[11111111111111111111111111111111 ComputeBudget111111111111111111111111111111]
      explained = [t1.fetch("source"), t1.fetch("destination"),
                   t2.fetch("source"), t2.fetch("destination")] + program_ids
      expect(keys - explained).to be_empty
    end
  end

  describe "getBlock_skipped_473995204 classification golden output" do
    let(:asset) { manifest.fetch("assets").find { |a| a["file"] == "getBlock_skipped_473995204_error.json" } }
    let(:expected) { YAML.load_file(expected_path(asset)) }

    it "maps -32007 plus request slot to SkippedSlot with the fixed reason" do
      fixture = JSON.parse(File.read(File.join(fixtures_dir, asset.fetch("file"))))

      expect(fixture.dig("error", "code")).to eq(-32_007)
      expect(expected.fetch("class")).to eq("Solana::Wire::RPC::SkippedSlot")
      expect(expected.fetch("slot")).to eq(asset.dig("request_params", "slot"))
      expect(expected.fetch("reason")).to eq("skipped_or_missing")

      error = Solana::Wire::RPC::SkippedSlot.new(slot: expected.fetch("slot"))
      expect(error.reason).to eq(expected.fetch("reason").to_sym)
    end
  end

  describe "getTransaction raw encoding negative golden output" do
    let(:asset) { manifest.fetch("assets").find { |a| a["file"] == "getTransaction.json" } }
    let(:expected) { YAML.load_file(expected_path(asset)) }

    it "names a real UnsupportedEncoding error class" do
      klass = Object.const_get(expected.fetch("raises"))
      expect(klass).to eq(Solana::Wire::UnsupportedEncoding)
      expect(klass).to be < Solana::Wire::Error
    end

    it "is a raw json (non-jsonParsed) transaction result" do
      fixture = JSON.parse(File.read(File.join(fixtures_dir, asset.fetch("file"))))
      message = fixture.dig("transaction", "message")

      expect(fixture).not_to include("result", "jsonrpc") # result_only envelope
      expect(message).to include("instructions", "accountKeys", "addressTableLookups")
      expect(asset.fetch("encoding")).to eq("json")
      expect(asset.fetch("role")).to eq("negative_input")
    end
  end

  it "covers the M3 fixture-matrix rows with declared assets" do
    files = manifest.fetch("assets").map { |asset| asset.fetch("file") }

    # docs/PLAN.md "Fixture 覆盖矩阵" M3 minimum rows
    required = %w[
      getBlock_473995108_multi_hop.json
      getBlock_skipped_473995204_error.json
      getTransaction.json
      getTransaction_raydium_swap.json
      v0_matrix_legacy_block.json
      v0_matrix_empty_alt_block.json
      v0_matrix_nonempty_alt_transaction.json
      v1_matrix_transaction.json
      v0_matrix_mixed_versions_block.json
      v0_matrix_unknown_version_transaction.json
      spl_plain_transfer_resolved.json
      spl_zero_diff_pairing.json
      spl_same_account_multihop.json
      token2022_safe_extensions.json
      token2022_denied_extension.json
      token2022_unknown_extension.json
      token2022_missing_mint_context.json
      tx_result_failed_transaction.json
      tx_result_fee_only.json
      tx_result_close_account_wsol.json
      rpc_version_unsupported_error.json
      rpc_block_unavailable_error.json
      rpc_param_error.json
      numeric_edge_2pow53_plus1.json
      numeric_edge_u64_max.json
      numeric_edge_zero.json
      numeric_edge_float_amount.json
      numeric_edge_corrupted_uiAmount.json
    ]
    expect(files).to include(*required)
  end

  it "lists the remaining (M4 request-side) planned gaps" do
    planned = manifest.fetch("planned")
    categories = planned.map { |entry| entry.fetch("category") }

    expect(categories).to eq(%w[input_shapes version_request_matrix])
    planned.each do |entry|
      expect(entry.fetch("missing")).to be_an(Array)
      expect(entry.fetch("missing")).not_to be_empty
    end
  end
end
