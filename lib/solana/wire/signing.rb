# frozen_string_literal: true

require "ed25519"

module Solana
  module Wire
    # Ed25519 signing with the standard algorithm and standard verification
    # (docs/ARCHITECTURE.md §3.5). Key material stays in memory; it is never
    # serialized, logged or embedded into error messages.
    module Signing
      SEED_BYTES = 32
      SIGNATURE_BYTES = 64

      class Error < Wire::Error; end

      # Seed material has the wrong length or type.
      class InvalidSeed < Error; end

      # A signature blob does not have the standard 64-byte length.
      class InvalidSignature < Error; end

      # In-memory Ed25519 signing key (32-byte seed wrapper).
      class Key
        attr_reader :signing_key

        def initialize(seed)
          unless seed.is_a?(String) && seed.bytesize == SEED_BYTES
            raise InvalidSeed, "seed must be #{SEED_BYTES} raw bytes"
          end

          @signing_key = Ed25519::SigningKey.new(seed.b)
        end

        def self.generate
          from_seed(Ed25519::SigningKey.generate.seed)
        end

        def self.from_seed(seed)
          new(seed)
        end

        def seed
          signing_key.seed
        end

        def public_key_bytes
          signing_key.verify_key.to_bytes
        end

        def public_key_base58
          Addresses.base58_encode(public_key_bytes)
        end

        # Signs the raw message bytes (for v0 messages that includes the
        # 0x80 version prefix).
        def sign(message)
          signing_key.sign(message.b)
        end
      end

      # Standard Ed25519 verification of the raw message bytes. Returns true
      # or false; never throws on mismatch.
      def verify(public_key, message, signature)
        unless public_key.is_a?(String) && public_key.bytesize == Addresses::PUBKEY_BYTES
          raise Error, "public key must be #{Addresses::PUBKEY_BYTES} raw bytes"
        end
        unless signature.is_a?(String) && signature.bytesize == SIGNATURE_BYTES
          raise InvalidSignature, "signature must be #{SIGNATURE_BYTES} raw bytes"
        end

        Ed25519::VerifyKey.new(public_key.b).verify(signature.b, message.b)
        true
      rescue Ed25519::VerifyError
        false
      end

      module_function :verify
    end
  end
end
