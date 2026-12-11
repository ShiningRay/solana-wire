# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::RPC::Client do
  subject(:client) do
    described_class.new(transport, commitment: "confirmed", logger: logger)
  end

  let(:requests) { [] }
  let(:script) { [] }
  let(:logger) { [] }

  # Counting fake transport: records every (method, params, idempotent) call
  # and replays scripted results/exceptions. Proves call budgets.
  let(:transport) do
    Class.new do
      attr_reader :calls

      def initialize(requests, script)
        @requests = requests
        @script = script
      end

      def request(method, params, idempotent: false)
        @requests << { method: method, params: params, idempotent: idempotent }
        scripted = @script.shift
        raise scripted if scripted.is_a?(Exception)

        scripted
      end
    end.new(requests, script)
  end

  def call_error(code, message)
    Solana::Wire::RPC::CallError.new(code: code, message: message)
  end

  describe "read version matrix" do
    it "defaults full-block reads to maxSupportedTransactionVersion 1" do
      script << { "parentSlot" => 1, "transactions" => [] }

      client.get_block(473_995_108)

      expect(requests).to contain_exactly(
        hash_including(method: "getBlock",
                       params: [473_995_108,
                                hash_including(maxSupportedTransactionVersion: 1,
                                               encoding: "jsonParsed",
                                               commitment: "confirmed")],
                       idempotent: true)
      )
    end

    it "upgrades an omitted/0 read to version 1 exactly once on explicit version-unsupported" do
      script << call_error(-32_000, "Transaction version not supported")
      script << { "parentSlot" => 2, "transactions" => [] }

      client.get_block(473_995_109, max_supported_transaction_version: 0)

      versions = requests.map { |req| req[:params][1][:maxSupportedTransactionVersion] }
      aggregate_failures do
        expect(versions).to eq([0, 1]) # single upgrade, same slot, same other params
        expect(requests.length).to eq(2)
        expect(requests[1][:params][0]).to eq(473_995_109)
        expect(requests[1][:params][1][:commitment]).to eq("confirmed")
      end
    end

    it "never retries a version-1 request (hosts switch nodes instead)" do
      script << call_error(-32_000, "Transaction version not supported")

      expect { client.get_block(473_995_110) }.to raise_error(Solana::Wire::RPC::VersionUnsupported)
      expect(requests.length).to eq(1)
    end
  end

  describe "null and error semantics" do
    it "maps getBlock null to BlockUnavailable" do
      script << nil

      expect { client.get_block(473_995_204) }.to raise_error(Solana::Wire::RPC::BlockUnavailable, /473995204/)
    end

    it "maps getTransaction null to NotFound" do
      script << nil

      expect { client.get_transaction("SIG") }.to raise_error(Solana::Wire::RPC::NotFound, /SIG/)
    end

    it "maps -32007 plus getBlock request context to SkippedSlot with the requested slot" do
      script << call_error(-32_007, "Slot 473995204 was skipped, or missing due to ledger jump")

      expect { client.get_block(473_995_204) }
        .to raise_error(Solana::Wire::RPC::SkippedSlot) { |e| expect(e.slot).to eq(473_995_204) }
    end

    it "does not parse the slot out of the error message" do
      script << call_error(-32_007, "Slot 999 was skipped, or missing due to ledger jump")

      expect { client.get_block(473_995_204) }
        .to raise_error(Solana::Wire::RPC::SkippedSlot) { |e| expect(e.slot).to eq(473_995_204) }
    end

    it "passes plain RPC errors through as CallError" do
      script << call_error(-32_602, "Invalid params")

      expect { client.get_block(1) }
        .to raise_error(Solana::Wire::RPC::CallError) { |e| expect(e.code).to eq(-32_602) }
    end
  end

  describe "no retry stacking" do
    it "keeps exactly one transport call per read (host owns failover)" do
      script << { "parentSlot" => 1, "transactions" => [] }

      client.get_block(1)
      expect(requests.length).to eq(1)
    end

    it "surfaces every read as explicitly idempotent to the transport" do
      script << { "parentSlot" => 1, "transactions" => [] }
      script << nil # getTransaction null is fine here; NotFound is not the subject

      client.get_block(1)
      expect { client.get_transaction("SIG") }.to raise_error(Solana::Wire::RPC::NotFound)
      expect(requests.map { |req| req[:idempotent] }).to eq([true, true])
    end
  end

  describe "construction" do
    it "requires an injected transport" do
      expect { described_class.new(Object.new) }.to raise_error(Solana::Wire::InvalidInput, /transport/)
    end
  end
end
