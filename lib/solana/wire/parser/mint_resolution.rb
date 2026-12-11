# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Mint metadata resolution and the Token-2022 extension policy gate
      # (docs/ARCHITECTURE.md §3.4.1). Instance methods shared with the
      # walker: reads the parsed token-account index and the caller-provided
      # mint context.
      module MintResolution
        # Plain `transfer` carries no mint: resolve it from the response's
        # token balance entries (account address => mint/owner/decimals).
        def resolve_mint_and_decimals(type, info, path:)
          return from_instruction_mint(info, path: path) if type == "transfer_checked"

          from_token_balances(info, path: path)
        end

        def from_instruction_mint(info, path:)
          mint = info["mint"]
          unless mint.is_a?(String) && !mint.empty?
            issue(:missing_context, path: path, program_id: nil, detail: "transfer_checked without mint")
            return [nil, nil]
          end
          [mint, Amount.parse(info["decimals"])]
        end

        def from_token_balances(info, path:)
          entry = token_accounts[info["source"]]
          unless entry
            issue(:missing_context, path: path, program_id: nil,
                                    detail: "source token account absent from token balances")
            return [nil, nil]
          end
          [entry[:mint], entry[:decimals]]
        end

        # Token-2022 extension policy (docs/ARCHITECTURE.md §3.4.1): caller
        # must prefetch mint metadata; denied and unknown extensions fail
        # closed.
        def extensions_clean?(mint, path:)
          metadata = context.mint_metadata(mint)
          unless metadata.is_a?(Hash)
            issue(:missing_context, path: path, program_id: nil,
                                    detail: "no prefetched metadata for Token-2022 mint #{mint}")
            return false
          end

          extensions = Array(metadata[:extensions] || metadata["extensions"])
          extensions.all? { |extension| extension_clean?(mint, extension.to_sym, path: path) }
        end

        def extension_clean?(mint, name, path:)
          return true if Instructions::Token2022::PASSED_EXTENSIONS.include?(name)

          code = if Instructions::Token2022::DENIED_EXTENSIONS.include?(name)
                   :value_semantic_extension
                 else
                   :unknown_extension
                 end
          issue(code, path: path, program_id: nil,
                      detail: "mint #{mint} declares #{code.to_s.tr('_', ' ')}: #{name}")
          false
        end

        def decimals_of(mint)
          metadata = context.mint_metadata(mint)
          metadata && (metadata[:decimals] || metadata["decimals"])
        end
      end
    end
  end
end
