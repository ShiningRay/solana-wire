# frozen_string_literal: true

module Solana
  module Wire
    module Addresses
      # Associated Token Account derivation (docs/ARCHITECTURE.md §3.3).
      #
      # The ATA program is fixed for the mainnet-compatible derivation; the
      # seeds are [owner, token_program_id, mint], so Token and Token-2022
      # yield different accounts for the same owner/mint pair.
      #
      # An optional injected `cache` must respond to `fetch(key) { ... }`
      # (Rails-cache compatible). Cache hits and misses return identical
      # values; the key carries a layout version plus every input, so two
      # token programs can never collide.
      module Ata
        CACHE_LAYOUT_VERSION = 1

        module_function

        def associated_token_address(owner:, mint:, token_program_id: Addresses::TOKEN_PROGRAM_ID,
                                     ata_program_id: Addresses::ASSOCIATED_TOKEN_PROGRAM_ID, cache: nil)
          if cache
            cache.fetch(cache_key(owner: owner, mint: mint, token_program_id: token_program_id,
                                  ata_program_id: ata_program_id)) do
              derive(owner: owner, mint: mint, token_program_id: token_program_id,
                     ata_program_id: ata_program_id)
            end
          else
            derive(owner: owner, mint: mint, token_program_id: token_program_id,
                   ata_program_id: ata_program_id)
          end
        end

        def cache_key(owner:, mint:, token_program_id:, ata_program_id:)
          [
            :solana_wire, :ata, CACHE_LAYOUT_VERSION,
            owner, token_program_id, mint, ata_program_id
          ].freeze
        end

        def derive(owner:, mint:, token_program_id:, ata_program_id:)
          address, _bump = Addresses.find_program_address(
            seeds: [
              Addresses.pubkey_bytes(owner),
              Addresses.pubkey_bytes(token_program_id),
              Addresses.pubkey_bytes(mint)
            ],
            program_id: ata_program_id
          )
          address
        end
      end
    end
  end
end
