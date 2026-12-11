# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Message do
  let(:key) { Solana::Wire::Signing::Key.from_seed("\x01" * 32) }
  let(:payer) { key.public_key_base58 } # AKnL4NNf3DGWZJS6cPknBuEGnVsV4A4m5tgebLHaRSZ9
  let(:dest) { "5QqxM7DABRnMPzbPdkErTJyHZPm9Ak1NMR9pKXMWud9q" }
  let(:mint) { "So11111111111111111111111111111111111111112" }
  let(:blockhash) { "FvPenPKWHJ5KoLZY5Y6rNB8ZpgLeDgUSMGz5MvtNvcdS" }
  let(:transfer) do
    Solana::Wire::Instructions::System.transfer(from: payer, to: dest, lamports: 19_796)
  end

  describe "legacy compile" do
    it "produces header, ordered keys, blockhash and compiled instructions" do
      message = described_class.legacy(payer: payer, instructions: [transfer], recent_blockhash: blockhash)

      aggregate_failures do
        expect(message.version).to eq(:legacy)
        expect(message.header).to eq([1, 0, 1]) # 1 signer, 0 readonly signers, 1 readonly other
        expect(message.account_keys).to eq([payer, dest, "11111111111111111111111111111111"])
        expect(message.signer_keys).to eq([payer])
        expect(message.instructions.length).to eq(1)
        expect(message.instructions[0].program_id_index).to eq(2)
        expect(message.instructions[0].account_indexes).to eq([0, 1])
        expect(message.instructions[0].data.unpack1("H*")).to eq("02000000544d000000000000")
        expect(message.serialize[0].unpack1("C")).to eq(1) # no version prefix, header[0] = 1
      end
    end

    it "pins a full golden byte layout" do
      message = described_class.legacy(payer: payer, instructions: [transfer], recent_blockhash: blockhash)
      hex = message.serialize.unpack1("H*")
      hex_of = ->(addr) { Solana::Wire::Addresses.pubkey_bytes(addr).unpack1("H*") }

      # header: 1 required signature, 0 readonly signed, 1 readonly unsigned;
      # shortvec(3 keys) + payer + destination + system program (32 bytes
      # each); recent blockhash; instruction: shortvec(1), program index 2,
      # shortvec(2), [0,1], shortvec(12 data bytes), tag u32le(2),
      # lamports u64le(19796)
      expect(hex).to eq(
        [
          "01", "00", "01", "03",
          hex_of.call(payer),
          hex_of.call(dest),
          "00" * 32,
          hex_of.call(blockhash),
          "01", "02", "02", "0001", "0c", "02000000", "544d000000000000"
        ].join
      )
    end

    it "merges duplicate accounts with OR-combined flags and keeps the payer first" do
      # SPL transfer whose authority is the payer (readonly signer flag) and
      # whose destination is also a transfer target (writable)
      spl = Solana::Wire::Instructions::SPLToken.transfer(
        source: mint, destination: dest, authority: payer, amount: 5
      )
      sys = Solana::Wire::Instructions::System.transfer(from: payer, to: mint, lamports: 1)
      message = described_class.legacy(payer: payer, instructions: [spl, sys], recent_blockhash: blockhash)

      # payer: first, signer (readonly from SPL) AND writable (from system)
      #   => writable signer group
      # mint: writable (SPL source, system destination) => writable other
      # dest: writable other; programs: readonly others
      expect(message.account_keys).to eq([payer, mint, dest, "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA",
                                          "11111111111111111111111111111111"])
      expect(message.header).to eq([1, 0, 2])
      expect(message.instructions[0].account_indexes).to eq([1, 2, 0])
    end

    it "supports readonly signers with correct header counts" do
      other_key = Solana::Wire::Signing::Key.from_seed("\x02" * 32)
      readonly_signer = other_key.public_key_base58
      spl = Solana::Wire::Instructions::SPLToken.transfer(
        source: mint, destination: dest, authority: readonly_signer, amount: 7
      )
      message = described_class.legacy(payer: payer, instructions: [spl], recent_blockhash: blockhash)

      # payer (writable signer), readonly signer, mint/dest (writable), program readonly
      expect(message.header).to eq([2, 1, 1])
      expect(message.account_keys).to eq([payer, readonly_signer, mint, dest,
                                          "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"])
      expect(message.signer_keys).to eq([payer, readonly_signer])
    end

    it "rejects non-Instruction inputs" do
      expect { described_class.legacy(payer: payer, instructions: [Object.new], recent_blockhash: blockhash) }
        .to raise_error(described_class::InvalidMessage)
    end
  end

  describe "v0 compile" do
    let(:table) { "8nzG6Bwdf3F7sDFeHGCRTJpQdsGzzLPpkNHZHgLMpsQF" }

    it "prefixes the 0x80 version byte and appends ALT lookups" do
      lookup = described_class::AddressTableLookup.new(
        account: table, writable_indexes: [3, 7], readonly_indexes: [1]
      )
      message = described_class.v0(payer: payer, instructions: [transfer],
                                   recent_blockhash: blockhash, address_table_lookups: [lookup])

      aggregate_failures do
        bytes = message.serialize
        expect(bytes[0].unpack1("C")).to eq(0x80)
        expect(message.version).to eq(:v0)
        # table account appended as readonly non-signer static key
        expect(message.account_keys.last).to eq(table)
        expect(message.header).to eq([1, 0, 2]) # dest + table readonly unsigned
        # lookup wire form: shortvec(1 lookup), table static index 3,
        # shortvec(2 writable), [3,7], shortvec(1 readonly), [1]
        lookup_wire = bytes[-7, 7]
        expect(lookup_wire.unpack1("H*")).to eq("01030203070101")
        expect(message.address_table_lookups.length).to eq(1)
      end
    end

    it "serializes zero lookups as shortvec(0)" do
      message = described_class.v0(payer: payer, instructions: [transfer],
                                   recent_blockhash: blockhash, address_table_lookups: [])
      bytes = message.serialize
      expect(bytes[0].unpack1("C")).to eq(0x80)
      # v0 body = legacy message + trailing lookup count byte
      legacy = described_class.legacy(payer: payer, instructions: [transfer], recent_blockhash: blockhash)
      expect(bytes[1..-2]).to eq(legacy.serialize)
      expect(bytes[-1].unpack1("C")).to eq(0) # lookup count
    end

    it "rejects out-of-range lookup indexes" do
      expect do
        described_class::AddressTableLookup.new(account: table, writable_indexes: [256], readonly_indexes: [])
      end.to raise_error(described_class::InvalidMessage)
    end
  end

  describe "v1" do
    it "refuses construction as an explicit 0.1.0 non-goal" do
      expect { described_class.v1(payer: payer, instructions: [], recent_blockhash: blockhash) }
        .to raise_error(Solana::Wire::UnsupportedVersion, /v1/)
    end
  end
end
