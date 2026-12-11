# frozen_string_literal: true

require "json"
require "solana/wire"

# M2 acceptance (docs/PLAN.md): the real dual-signature v0 transaction in
# fixtures/getTransaction.json (manifest: negative_input + signature_vector)
# is rebuilt message-by-message and both Ed25519 signatures are verified with
# standard verification. This is independent public evidence: the signatures
# were produced by real mainnet signers, not by this gem.
RSpec.describe "real dual-signature v0 transaction" do
  let(:fixture_path) { File.expand_path("../../../fixtures/getTransaction.json", __dir__) }
  let(:fixture) { JSON.parse(File.read(fixture_path)) }

  def rebuild_message(tx_json)
    message_json = tx_json.fetch("message")
    static_keys = message_json.fetch("accountKeys")
    header_json = message_json.fetch("header")
    header = [
      header_json.fetch("numRequiredSignatures"),
      header_json.fetch("numReadonlySignedAccounts"),
      header_json.fetch("numReadonlyUnsignedAccounts")
    ]

    compiled = message_json.fetch("instructions").map do |ix|
      Solana::Wire::Message::CompiledInstruction.new(
        program_id_index: ix.fetch("programIdIndex"),
        account_indexes: ix.fetch("accounts"),
        data: Solana::Wire::Addresses.base58_decode(ix.fetch("data"))
      )
    end

    lookups = (message_json.fetch("addressTableLookups") || []).map do |lookup|
      table_index = static_keys.index(lookup.fetch("accountKey"))
      raise "table account not in static keys" unless table_index

      Solana::Wire::Message::CompiledAddressTableLookup.new(
        account_key_index: table_index,
        writable_indexes: lookup.fetch("writableIndexes"),
        readonly_indexes: lookup.fetch("readonlyIndexes")
      )
    end

    Solana::Wire::Message::Compiled.new(
      version: :v0,
      header: header,
      account_keys: static_keys,
      recent_blockhash: message_json.fetch("recentBlockhash"),
      instructions: compiled,
      address_table_lookups: lookups
    )
  end

  it "is a v0 result with two signatures and empty declared ALTs" do
    aggregate_failures do
      expect(fixture).not_to include("jsonrpc") # result-only envelope
      expect(fixture.fetch("version")).to eq(0)
      expect(fixture.dig("transaction", "signatures").length).to eq(2)
      expect(fixture.dig("transaction", "message", "addressTableLookups")).to eq([])
      # ALT resolution happened off-message: loadedAccounts live in meta
      expect(fixture.dig("meta", "loadedAddresses", "writable")).to eq([])
      expect(fixture.dig("meta", "loadedAddresses", "readonly")).to eq([])
    end
  end

  it "rebuilds the message and verifies both signatures with standard Ed25519" do
    tx_json = fixture.fetch("transaction")
    message = rebuild_message(tx_json)
    message_bytes = message.serialize

    expect(message.num_required_signatures).to eq(2)
    expect(message.serialize[0].unpack1("C")).to eq(0x80) # v0 prefix

    signatures = tx_json.fetch("signatures").map do |sig|
      Solana::Wire::Addresses.base58_decode(sig)
    end
    message.signer_keys.each_with_index do |signer, i|
      verified = Solana::Wire::Signing.verify(
        Solana::Wire::Addresses.pubkey_bytes(signer), message_bytes, signatures[i]
      )
      expect(verified).to be(true), "signature #{i} did not verify against signer #{signer}"
    end
  end

  it "reassembles a wire transaction within the 1232-byte limit" do
    tx_json = fixture.fetch("transaction")
    message = rebuild_message(tx_json)
    signatures = tx_json.fetch("signatures").map do |sig|
      Solana::Wire::Addresses.base58_decode(sig)
    end
    full = Solana::Wire::Codec::ShortVec.encode(signatures.length) + signatures.join + message.serialize

    expect(full.bytesize).to be <= Solana::Wire::Transaction::MAX_TRANSACTION_BYTES
  end
end
