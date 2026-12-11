# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Codec::Borsh do
  def hex(bytes)
    bytes.unpack1("H*")
  end

  def unhex(str)
    [str].pack("H*")
  end

  describe "encode golden vectors" do
    it "writes unsigned integers little-endian" do
      aggregate_failures do
        expect(hex(described_class.encode { |w| w.u8(0) })).to eq("00")
        expect(hex(described_class.encode { |w| w.u8(255) })).to eq("ff")
        expect(hex(described_class.encode { |w| w.u16(1) })).to eq("0100")
        expect(hex(described_class.encode { |w| w.u16(65_535) })).to eq("ffff")
        expect(hex(described_class.encode { |w| w.u32(1) })).to eq("01000000")
        expect(hex(described_class.encode { |w| w.u32(128) })).to eq("80000000")
        expect(hex(described_class.encode { |w| w.u64(1) })).to eq("01#{'00' * 7}")
        expect(hex(described_class.encode { |w| w.u64((2**64) - 1) })).to eq("ff" * 8)
      end
    end

    it "writes signed integers two's complement little-endian" do
      aggregate_failures do
        expect(hex(described_class.encode { |w| w.i64(-1) })).to eq("ff" * 8)
        expect(hex(described_class.encode { |w| w.i64(300) })).to eq("2c01#{'00' * 6}")
        expect(hex(described_class.encode { |w| w.i64(-(2**63)) })).to eq("#{'00' * 7}80")
      end
    end

    it "writes bools as single 0/1 bytes" do
      aggregate_failures do
        expect(hex(described_class.encode { |w| w.bool(true) })).to eq("01")
        expect(hex(described_class.encode { |w| w.bool(false) })).to eq("00")
      end
    end

    it "writes pubkeys as 32 raw bytes" do
      bytes = unhex("ab" * 32)
      expect(described_class.encode { |w| w.pubkey(bytes) }).to eq(bytes)
    end

    it "writes strings with u32 LE UTF-8 byte length (multi-byte aware)" do
      aggregate_failures do
        expect(hex(described_class.encode { |w| w.string("a") })).to eq("0100000061")
        expect(hex(described_class.encode { |w| w.string("π") })).to eq("02000000cf80")
        expect(hex(described_class.encode { |w| w.string("一") })).to eq("03000000e4b880")
        expect(hex(described_class.encode { |w| w.string("") })).to eq("00000000")
      end
    end

    it "writes vectors with u32 LE length before elements" do
      aggregate_failures do
        expect(hex(described_class.encode { |w| w.vec([1, 2, 3]) { |el, wr| wr.u8(el) } }))
          .to eq("03000000010203")
        expect(hex(described_class.encode { |w| w.vec([]) { |el, wr| wr.u8(el) } }))
          .to eq("00000000")
      end
    end

    it "writes options with 0x00/0x01 tags" do
      aggregate_failures do
        expect(hex(described_class.encode { |w| w.option(nil) })).to eq("00")
        expect(hex(described_class.encode { |w| w.option(7) { |v, wr| wr.u8(v) } })).to eq("0107")
      end
    end
  end

  describe "decode golden vectors" do
    it "reads unsigned integers little-endian" do
      described_class.decode(unhex("ff0100000080000000")) do |r|
        aggregate_failures do
          expect(r.u8).to eq(255)
          expect(r.u32).to eq(1)
          expect(r.u32).to eq(128)
        end
      end
    end

    it "round-trips every primitive" do
      bytes = described_class.encode do |w|
        w.u8(7)
        w.u16(300)
        w.u32(70_000)
        w.u64(2**63)
        w.i64(-5)
        w.bool(true)
        w.pubkey(unhex("cd" * 32))
        w.string("山")
        w.vec([9, 8]) { |el, wr| wr.u8(el) }
        w.option(42) { |v, wr| wr.u8(v) }
        w.option(nil)
      end
      described_class.decode(bytes) do |r|
        aggregate_failures do
          expect(r.u8).to eq(7)
          expect(r.u16).to eq(300)
          expect(r.u32).to eq(70_000)
          expect(r.u64).to eq(2**63)
          expect(r.i64).to eq(-5)
          expect(r.bool).to be(true)
          expect(r.pubkey).to eq(unhex("cd" * 32))
          expect(r.string).to eq("山")
          expect(r.vec(&:u8)).to eq([9, 8])
          expect(r.option(&:u8)).to eq(42)
          expect(r.option(&:u8)).to be_nil
        end
      end
    end

    it "decodes multi-byte UTF-8 strings by byte length" do
      value = described_class.decode(unhex("02000000cf80"), &:string)
      expect(value).to eq("π")
    end
  end

  describe "decode rejection paths" do
    it "rejects truncated input" do
      expect { described_class.decode(unhex("01020304050607"), &:u64) }
        .to raise_error(Solana::Wire::Codec::TruncatedInput, /need 8 bytes/)
    end

    it "rejects invalid bool and option tags" do
      aggregate_failures do
        expect { described_class.decode(unhex("02"), &:bool) }
          .to raise_error(Solana::Wire::Codec::InvalidTag, /bool/)
        expect { described_class.decode(unhex("05")) { |r| r.option { |_r| r.u8 } } }
          .to raise_error(Solana::Wire::Codec::InvalidTag, /option/)
      end
    end

    it "rejects trailing bytes by default" do
      expect { described_class.decode(unhex("0102"), &:u8) }
        .to raise_error(Solana::Wire::Codec::TrailingBytes, /1 unexpected/)
    end

    it "validates declared lengths before allocation" do
      # declares 5 vec elements but only 1 byte remains
      expect { described_class.decode(unhex("0500000001")) { |r| r.vec(&:u8) } }
        .to raise_error(Solana::Wire::Codec::LengthLimit, /declared length 5/)
      # a huge declared string length cannot over-allocate either
      expect { described_class.decode(unhex("ffffffff01"), &:string) }
        .to raise_error(Solana::Wire::Codec::LengthLimit)
    end

    it "rejects malformed UTF-8 strings" do
      expect { described_class.decode(unhex("01000000ff"), &:string) }
        .to raise_error(Solana::Wire::Codec::InvalidUtf8)
    end

    it "rejects fixed prefix mismatches" do
      expect { described_class.decode(unhex("41")) { |r| r.fixed("B") } }
        .to raise_error(Solana::Wire::Codec::InvalidTag, /fixed prefix/)
      described_class.decode(unhex("4142")) { |r| r.fixed("AB") }
    end
  end

  describe "encode rejection paths" do
    it "rejects integers outside fixed-width ranges" do
      aggregate_failures do
        expect { described_class.encode { |w| w.u8(-1) } }
          .to raise_error(Solana::Wire::Codec::IntegerOutOfRange)
        expect { described_class.encode { |w| w.u64(2**64) } }
          .to raise_error(Solana::Wire::Codec::IntegerOutOfRange)
        expect { described_class.encode { |w| w.i64(2**63) } }
          .to raise_error(Solana::Wire::Codec::IntegerOutOfRange)
        expect { described_class.encode { |w| w.u32(1.5) } }
          .to raise_error(Solana::Wire::Codec::IntegerOutOfRange)
      end
    end

    it "rejects non-boolean bool values" do
      expect { described_class.encode { |w| w.bool(1) } }
        .to raise_error(Solana::Wire::Codec::InvalidTag, /bool/)
    end

    it "rejects invalid UTF-8 and non-String payloads" do
      bad = "x\xff".b.force_encoding(Encoding::UTF_8)
      expect { described_class.encode { |w| w.string(bad) } }
        .to raise_error(Solana::Wire::Codec::InvalidUtf8)
      expect { described_class.encode { |w| w.string(5) } }
        .to raise_error(Solana::Wire::InvalidInput)
    end

    it "rejects pubkeys with wrong byte length" do
      expect { described_class.encode { |w| w.pubkey("\xab" * 31) } }
        .to raise_error(Solana::Wire::Codec::LengthLimit, /32 bytes/)
    end
  end
end
