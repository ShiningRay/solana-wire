# frozen_string_literal: true

module Solana
  module Wire
    # Legacy and v0 message value objects and serialization
    # (docs/ARCHITECTURE.md §3.5). Compilation lives in
    # Solana::Wire::Message::Compiler; callers use Message.legacy / Message.v0.
    #
    # Wire layout:
    #   legacy: header | static keys | recent blockhash | compiled instructions
    #   v0:     0x80 | header | static keys | recent blockhash | compiled
    #           instructions | address table lookups
    module Message
      VERSION_BYTE_V0 = 0x80
      HEADER_BYTES = 3
      VERSIONS = %i[legacy v0].freeze

      class Error < Wire::Error; end

      # A referenced account or instruction shape is not usable.
      class InvalidMessage < Error; end

      # One v0 address-table lookup provided by the caller: the table
      # account plus the u8 indexes it stands in for. The table account
      # becomes a readonly non-signer static key at compile time.
      AddressTableLookup = Data.define(:account, :writable_indexes, :readonly_indexes) do
        def initialize(**attrs)
          Addresses.pubkey_bytes(attrs.fetch(:account))
          %i[writable_indexes readonly_indexes].each do |key|
            indexes = attrs.fetch(key)
            unless indexes.is_a?(Array) && indexes.all? { |i| i.is_a?(Integer) && i.between?(0, 255) }
              raise InvalidMessage, "#{key} must be u8 Integers"
            end

            attrs[key] = indexes.freeze
          end
          super
        end
      end

      # A compiled instruction (all accounts resolved to static-key indexes).
      CompiledInstruction = Data.define(:program_id_index, :account_indexes, :data) do
        def initialize(**attrs)
          super(
            program_id_index: attrs.fetch(:program_id_index),
            account_indexes: attrs.fetch(:account_indexes).freeze,
            data: attrs.fetch(:data).b.freeze
          )
        end

        def serialize
          [program_id_index].pack("C") +
            Codec::ShortVec.encode(account_indexes.length) + account_indexes.pack("C*") +
            Codec::ShortVec.encode(data.bytesize) + data
        end
      end

      # Wire form of an address table lookup: the table's static-key index
      # followed by writable/readonly u8 index lists.
      CompiledAddressTableLookup = Data.define(
        :account_key_index, :writable_indexes, :readonly_indexes
      ) do
        def initialize(**attrs)
          super(
            account_key_index: attrs.fetch(:account_key_index),
            writable_indexes: attrs.fetch(:writable_indexes).freeze,
            readonly_indexes: attrs.fetch(:readonly_indexes).freeze
          )
        end

        def serialize
          [account_key_index].pack("C") +
            Codec::ShortVec.encode(writable_indexes.length) + writable_indexes.pack("C*") +
            Codec::ShortVec.encode(readonly_indexes.length) + readonly_indexes.pack("C*")
        end
      end

      # v1 message construction is an explicit 0.1.0 non-goal; the compiler
      # refuses it and reading v1 jsonParsed is M3 scope.
      module_function

      def legacy(payer:, instructions:, recent_blockhash:)
        Compiler.compile(version: :legacy, payer: payer, instructions: instructions,
                         recent_blockhash: recent_blockhash, address_table_lookups: [])
      end

      def v0(payer:, instructions:, recent_blockhash:, address_table_lookups:)
        Compiler.compile(version: :v0, payer: payer, instructions: instructions,
                         recent_blockhash: recent_blockhash, address_table_lookups: address_table_lookups)
      end

      def v1(**_kwargs)
        raise UnsupportedVersion, "v1 message construction is out of 0.1.0 scope"
      end

      private_constant :VERSIONS
    end
  end
end
