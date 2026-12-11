# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Signing do
  let(:key) { described_class::Key.from_seed("\x01" * 32) }
  let(:message) { "wire message bytes".b }

  it "derives a stable public key from a fixed seed" do
    expect(key.public_key_base58).to eq("AKnL4NNf3DGWZJS6cPknBuEGnVsV4A4m5tgebLHaRSZ9")
    expect(key.public_key_bytes.bytesize).to eq(32)
  end

  it "rejects seeds with the wrong length" do
    aggregate_failures do
      expect { described_class::Key.from_seed("\x01" * 31) }.to raise_error(described_class::InvalidSeed)
      expect { described_class::Key.from_seed(nil) }.to raise_error(described_class::InvalidSeed)
    end
  end

  it "signs deterministically and verifies with the standard algorithm" do
    signature = key.sign(message)
    expect(signature.bytesize).to eq(64)
    # Ed25519 is deterministic: same seed + same message => same signature
    expect(key.sign(message)).to eq(signature)
    expect(described_class.verify(key.public_key_bytes, message, signature)).to be(true)
  end

  it "fails verification for tampered messages or signatures without raising" do
    signature = key.sign(message)
    tampered_message = message.dup
    tampered_message[0] = (message[0].ord ^ 1).chr
    tampered_signature = signature.dup
    tampered_signature[10] = (signature[10].ord ^ 1).chr

    aggregate_failures do
      expect(described_class.verify(key.public_key_bytes, tampered_message, signature)).to be(false)
      expect(described_class.verify(key.public_key_bytes, message, tampered_signature)).to be(false)
    end
  end

  it "fails verification with a different key" do
    other = described_class::Key.generate
    signature = key.sign(message)
    expect(described_class.verify(other.public_key_bytes, message, signature)).to be(false)
  end

  it "rejects malformed keys and signatures" do
    signature = key.sign(message)
    aggregate_failures do
      expect { described_class.verify("\x01" * 31, message, signature) }
        .to raise_error(described_class::Error, /public key/)
      expect { described_class.verify(key.public_key_bytes, message, "\x01" * 63) }
        .to raise_error(described_class::InvalidSignature)
    end
  end

  it "generates usable random keys" do
    generated = described_class::Key.generate
    signature = generated.sign(message)
    expect(described_class.verify(generated.public_key_bytes, message, signature)).to be(true)
  end
end
