# frozen_string_literal: true

module Solana
  module Wire
    module Message
      # Compiled message value object.
      Compiled = Data.define(
        :version, :header, :account_keys, :recent_blockhash,
        :instructions, :address_table_lookups
      ) do
        def initialize(**attrs)
          validate_version!(attrs.fetch(:version))
          validate_header!(attrs.fetch(:header))
          validate_keys!(attrs.fetch(:account_keys))
          super(**normalized(attrs))
        end

        def num_required_signatures
          header[0]
        end

        # Signers in signature order: the positions of the first
        # num_required_signatures static keys.
        def signer_keys
          account_keys.first(num_required_signatures)
        end

        def serialize
          prefix = version == :v0 ? [VERSION_BYTE_V0].pack("C") : ""
          prefix + serialize_body + serialize_lookups
        end

        private

        def normalized(attrs)
          {
            version: attrs.fetch(:version),
            header: attrs.fetch(:header).freeze,
            account_keys: attrs.fetch(:account_keys).freeze,
            recent_blockhash: attrs.fetch(:recent_blockhash),
            instructions: attrs.fetch(:instructions).freeze,
            address_table_lookups: (attrs.fetch(:address_table_lookups) || []).freeze
          }
        end

        def validate_version!(version)
          return if VERSIONS.include?(version)

          raise UnsupportedVersion, "0.1.0 builds legacy and v0 messages only, got #{version.inspect}"
        end

        def validate_header!(header)
          return if header.is_a?(Array) && header.length == HEADER_BYTES &&
                    header.all? { |h| h.is_a?(Integer) && h.between?(0, 255) }

          raise InvalidMessage, "header must be three u8 values"
        end

        def validate_keys!(keys)
          return if keys.is_a?(Array) && keys.length.between?(1, 255) && keys.all?(String)

          raise InvalidMessage, "account_keys must be non-empty base58 Strings"
        end

        def serialize_body
          body = +header.pack("C*")
          append_accounts(body)
          body << Addresses.pubkey_bytes(recent_blockhash)
          body << Codec::ShortVec.encode(instructions.length)
          instructions.each { |ix| body << ix.serialize }
          body.b
        end

        def append_accounts(body)
          body << Codec::ShortVec.encode(account_keys.length)
          account_keys.each { |key| body << Addresses.pubkey_bytes(key) }
        end

        def serialize_lookups
          return "" unless version == :v0

          lookups = +Codec::ShortVec.encode(address_table_lookups.length)
          address_table_lookups.each { |lookup| lookups << lookup.serialize }
          lookups.b
        end
      end
    end
  end
end
