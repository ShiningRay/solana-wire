# frozen_string_literal: true

module Solana
  module Wire
    # Transaction assembly and signing (docs/ARCHITECTURE.md §3.5).
    #
    # Wire form: shortvec(signature count) + N x 64-byte signatures +
    # serialized message. The 1232-byte size limit applies to this complete
    # legacy/v0 transaction (1232 accepted, 1233 rejected); it does not apply
    # to v1, which 0.1.0 never builds.
    class Transaction
      MAX_TRANSACTION_BYTES = 1232
      SIGNATURE_BYTES = Signing::SIGNATURE_BYTES

      class Error < Wire::Error; end

      # The complete serialized transaction exceeds 1232 bytes.
      class TransactionTooLarge < Error; end

      # Signing keys do not cover the required signers in message order.
      class SigningKeysMismatch < Error; end

      attr_reader :message, :signatures

      def initialize(message)
        raise Error, "transaction requires a Message::Compiled" unless message.is_a?(Message::Compiled)

        @message = message
        @signatures = []
      end

      # Signs all required signers with the given keys, in message signer
      # order. Keys are matched by public key; re-signing replaces previous
      # signatures.
      def sign(*keys)
        keys.flatten!
        check_keys!(keys)
        message_bytes = message.serialize
        @signatures = message.signer_keys.each_with_index.map do |_signer, i|
          keys[i].sign(message_bytes)
        end
        self
      end

      # Complete wire bytes with the 1232-byte limit enforced before any
      # encoding.
      def to_bytes
        raise Error, "transaction is not signed yet" if @signatures.empty?

        bytes = Codec::ShortVec.encode(@signatures.length) + @signatures.join + message.serialize
        if bytes.bytesize > MAX_TRANSACTION_BYTES
          raise TransactionTooLarge, "serialized transaction is #{bytes.bytesize} bytes (max #{MAX_TRANSACTION_BYTES})"
        end

        bytes.b
      end

      def to_base64
        [to_bytes].pack("m0") # strict base64 without the base64 gem
      end

      def to_base58
        Addresses.base58_encode(to_bytes)
      end

      # Standard Ed25519 verification of every signature against the raw
      # message bytes.
      def verify_signatures
        message_bytes = message.serialize
        message.signer_keys.each_with_index.all? do |signer, i|
          signature = @signatures[i]
          signature && Signing.verify(Addresses.pubkey_bytes(signer), message_bytes, signature)
        end
      end

      private

      def check_keys!(keys)
        signers = message.signer_keys
        unless keys.length == signers.length
          raise SigningKeysMismatch,
                "message requires #{signers.length} signature(s), got #{keys.length}"
        end

        keys.each_with_index do |key, i|
          next if key.respond_to?(:public_key_base58) && key.public_key_base58 == signers[i]

          raise SigningKeysMismatch, "signing key #{i} does not match required signer #{signers[i]}"
        end
      end
    end
  end
end
