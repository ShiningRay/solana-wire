# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Transaction do
  let(:key) { Solana::Wire::Signing::Key.from_seed("\x01" * 32) }
  let(:second_key) { Solana::Wire::Signing::Key.from_seed("\x02" * 32) }
  let(:payer) { key.public_key_base58 }
  let(:dest) { "5QqxM7DABRnMPzbPdkErTJyHZPm9Ak1NMR9pKXMWud9q" }
  let(:blockhash) { "FvPenPKWHJ5KoLZY5Y6rNB8ZpgLeDgUSMGz5MvtNvcdS" }
  let(:system_program) { "11111111111111111111111111111111" }

  def legacy_message(instructions: nil)
    instructions ||= [Solana::Wire::Instructions::System.transfer(from: payer, to: dest, lamports: 19_796)]
    Solana::Wire::Message.legacy(payer: payer, instructions: instructions, recent_blockhash: blockhash)
  end

  # Message with one system-program instruction carrying exactly `data_size`
  # arbitrary data bytes - legitimate at the wire level and used to hit
  # exact byte sizes. A large probe size keeps shortvec(data) at 2 bytes so
  # arithmetic stays linear in data_size.
  def sized_message(data_size, version: :legacy, lookup: nil)
    compiled = Solana::Wire::Message::CompiledInstruction.new(
      program_id_index: 1, account_indexes: [0], data: ("\x00" * data_size).b
    )
    Solana::Wire::Message::Compiled.new(
      version: version,
      header: [1, 0, 1],
      account_keys: [payer, system_program],
      recent_blockhash: blockhash,
      instructions: [compiled],
      address_table_lookups: lookup ? [lookup] : []
    )
  end

  def signed_bytes(message, *keys)
    described_class.new(message).sign(*keys).to_bytes
  end

  describe "sign" do
    it "signs in message signer order and produces shortvec(sigs) + 64N + message" do
      message = legacy_message
      transaction = described_class.new(message).sign(key)
      bytes = transaction.to_bytes

      expect(bytes[0].unpack1("C")).to eq(1) # shortvec(1 signature)
      expect(bytes[1, 64].bytesize).to eq(64)
      expect(bytes[65..]).to eq(message.serialize)
      expect(transaction.signatures).to eq([bytes[1, 64]])
      expect(bytes.bytesize).to eq(65 + message.serialize.bytesize)
    end

    it "supports multiple signing keys in signer order" do
      readonly_signer = second_key.public_key_base58
      spl = Solana::Wire::Instructions::SPLToken.transfer(
        source: "So11111111111111111111111111111111111111112", destination: dest,
        authority: readonly_signer, amount: 7
      )
      message = Solana::Wire::Message.legacy(payer: payer, instructions: [spl], recent_blockhash: blockhash)
      transaction = described_class.new(message).sign(key, second_key)

      aggregate_failures do
        expect(transaction.to_bytes[0].unpack1("C")).to eq(2)
        expect(transaction.verify_signatures).to be(true)
      end
    end

    it "rejects wrong keys, wrong count and unsigned access" do
      aggregate_failures do
        expect { described_class.new(legacy_message).sign(second_key) }
          .to raise_error(described_class::SigningKeysMismatch, /does not match/)
        expect { described_class.new(legacy_message).sign(key, second_key) }
          .to raise_error(described_class::SigningKeysMismatch, /requires 1/)
        expect { described_class.new(legacy_message).to_bytes }
          .to raise_error(described_class::Error, /not signed/)
      end
    end
  end

  describe "outputs" do
    it "round-trips base64 and base58 forms of the same bytes" do
      transaction = described_class.new(legacy_message).sign(key)
      base64 = transaction.to_base64
      base58 = transaction.to_base58

      expect(base64).not_to include("\n") # strict encoding
      expect(base64.unpack1("m0")).to eq(transaction.to_bytes)
      expect(Solana::Wire::Addresses.base58_decode(base58)).to eq(transaction.to_bytes)
    end
  end

  describe "1232-byte size gate" do
    it "accepts exactly 1232 bytes and rejects 1233 (legacy)" do
      probe = sized_message(2000)
      data_size = Solana::Wire::Transaction::MAX_TRANSACTION_BYTES - 65 - probe.serialize.bytesize + 2000

      expect(signed_bytes(sized_message(data_size), key).bytesize).to eq(1232)
      expect { signed_bytes(sized_message(data_size + 1), key) }
        .to raise_error(described_class::TransactionTooLarge, /1233 bytes/)
    end

    it "applies to v0 transactions with ALT lookups too" do
      lookup = Solana::Wire::Message::CompiledAddressTableLookup.new(
        account_key_index: 1, writable_indexes: [3, 7], readonly_indexes: [1]
      )
      probe = sized_message(2000, version: :v0, lookup: lookup)
      data_size = Solana::Wire::Transaction::MAX_TRANSACTION_BYTES - 65 - probe.serialize.bytesize + 2000

      expect(signed_bytes(sized_message(data_size, version: :v0, lookup: lookup), key).bytesize).to eq(1232)
      expect { signed_bytes(sized_message(data_size + 1, version: :v0, lookup: lookup), key) }
        .to raise_error(described_class::TransactionTooLarge)
    end

    it "applies to multi-signature transactions" do
      readonly_signer = second_key.public_key_base58
      spl = Solana::Wire::Instructions::SPLToken.transfer(
        source: "So11111111111111111111111111111111111111112", destination: dest,
        authority: readonly_signer, amount: 7
      )
      message = Solana::Wire::Message.legacy(payer: payer, instructions: [spl], recent_blockhash: blockhash)
      transaction = described_class.new(message).sign(key, second_key)
      expect(transaction.to_bytes.bytesize).to be <= Solana::Wire::Transaction::MAX_TRANSACTION_BYTES
    end
  end

  describe "verify_signatures" do
    it "detects a signature transplanted onto a different message" do
      original = described_class.new(legacy_message).sign(key)
      expect(original.verify_signatures).to be(true)

      other_transfer = Solana::Wire::Instructions::System.transfer(from: payer, to: dest, lamports: 1)
      forged = described_class.new(legacy_message(instructions: [other_transfer]))
      forged.instance_variable_set(:@signatures, original.signatures)
      expect(forged.verify_signatures).to be(false)
    end
  end

  describe "construction" do
    it "requires a compiled message" do
      expect { described_class.new("message") }.to raise_error(described_class::Error, /Compiled/)
    end
  end
end
