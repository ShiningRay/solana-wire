# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Codec::ShortVec do
  def hex(bytes)
    bytes.unpack1("H*")
  end

  def unhex(str)
    [str].pack("H*")
  end

  describe "encode" do
    it "covers the documented boundary values" do
      aggregate_failures do
        expect(hex(described_class.encode(0))).to eq("00")
        expect(hex(described_class.encode(127))).to eq("7f")
        expect(hex(described_class.encode(128))).to eq("8001")
        expect(hex(described_class.encode(16_383))).to eq("ff7f")
        expect(hex(described_class.encode(16_384))).to eq("808001")
        expect(hex(described_class.encode(65_535))).to eq("ffff03")
      end
    end

    it "is a different codec than Borsh u32 (128 => 80 01, not 80 00 00 00)" do
      expect(hex(described_class.encode(128))).to eq("8001")
      expect(hex(Solana::Wire::Codec::Borsh.encode { |w| w.u32(128) })).to eq("80000000")
    end

    it "rejects negative, fractional and overflowing values" do
      aggregate_failures do
        expect { described_class.encode(-1) }.to raise_error(described_class::IntegerOutOfRange)
        expect { described_class.encode(1.5) }.to raise_error(described_class::IntegerOutOfRange)
        expect { described_class.encode(65_536) }.to raise_error(described_class::IntegerOutOfRange)
      end
    end
  end

  describe "decode" do
    it "round-trips the boundary values" do
      aggregate_failures do
        [0, 127, 128, 16_383, 16_384, 65_535].each do |value|
          expect(described_class.decode(described_class.encode(value))).to eq(value)
        end
      end
    end

    it "rejects truncated input ending on a continuation bit" do
      expect { described_class.decode(unhex("80")) }.to raise_error(described_class::TruncatedInput)
    end

    it "rejects values beyond u16" do
      # 0x7f + 0x7f<<7 + 0x04<<14 = 81919 > 65535
      expect { described_class.decode(unhex("ffff04")) }.to raise_error(described_class::Overflow)
    end

    it "rejects overlong (non-canonical) encodings" do
      aggregate_failures do
        expect { described_class.decode(unhex("8000")) } # 0 as two bytes
          .to raise_error(described_class::NonCanonicalEncoding)
        expect { described_class.decode(unhex("8100")) } # 1 as two bytes
          .to raise_error(described_class::NonCanonicalEncoding)
      end
    end

    it "rejects non-String input" do
      expect { described_class.decode(128) }.to raise_error(Solana::Wire::InvalidInput)
    end
  end
end
