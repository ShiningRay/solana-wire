# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Value context supplied by the caller (docs/ARCHITECTURE.md §3.6):
      # the parser never fetches mint/account data itself. `mints` maps mint
      # addresses to prefetched metadata:
      #   { mint_address => { decimals:, extensions:, owner? } }
      # Token-2022 extension metadata is mandatory for Token-2022
      # transfer_checked; unknown or denied extensions fail closed.
      class Context
        attr_reader :slot, :commitment, :mints, :transaction_index

        def initialize(slot:, commitment:, mints: {}, transaction_index: nil)
          raise InvalidInput, "context slot must be an Integer" unless slot.is_a?(Integer)
          unless commitment.is_a?(String) && !commitment.empty?
            raise InvalidInput, "context commitment must be a non-empty String"
          end
          raise InvalidInput, "context mints must be a Hash" unless mints.is_a?(Hash)

          @slot = slot
          @commitment = commitment
          @mints = mints.freeze
          @transaction_index = transaction_index
        end

        def self.wrap(context)
          unless context.is_a?(Context) || context.is_a?(Hash)
            raise InvalidInput, "context must be a Parser::Context or a Hash"
          end

          return context if context.is_a?(Context)

          new(
            slot: context[:slot],
            commitment: context[:commitment],
            mints: context[:mints] || {},
            transaction_index: context[:transaction_index]
          )
        end

        def mint_metadata(mint)
          @mints[mint]
        end

        # Block parsing iterates transactions with their block index; each
        # transaction gets the same slot/commitment/mints plus its index.
        def for_transaction(index)
          Context.new(slot: slot, commitment: commitment, mints: @mints, transaction_index: index)
        end
      end
    end
  end
end
