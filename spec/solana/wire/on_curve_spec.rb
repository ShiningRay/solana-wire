# frozen_string_literal: true

require "solana/wire"
require "ed25519"

RSpec.describe Solana::Wire::OnCurve do
  # Independent public vector: RFC 8032 §7.1 TEST 1 public key.
  let(:rfc8032_pubkey) { ["d75a980182b10ab7d54bfed3c96479344f733195e5753186fee60f0ad8e75f90"].pack("H*") }

  # Deterministic off-curve sample (cross-checked against the native ed25519
  # gem during development; 0x02 repeated never decompresses to a point).
  let(:off_curve) { ["02" * 32].pack("H*") }

  it "accepts standard Ed25519 public keys" do
    aggregate_failures do
      expect(described_class.on_curve?(rfc8032_pubkey)).to be(true)
      expect(described_class.on_curve?(Ed25519::SigningKey.generate.verify_key.to_bytes)).to be(true)
    end
  end

  it "rejects known off-curve bytes and malformed input" do
    aggregate_failures do
      expect(described_class.on_curve?(off_curve)).to be(false)
      expect(described_class.on_curve?("\xff" * 32)).to be(false)
      expect(described_class.on_curve?(rfc8032_pubkey[0, 31])).to be(false)
      expect(described_class.on_curve?(nil)).to be(false)
    end
  end
end
