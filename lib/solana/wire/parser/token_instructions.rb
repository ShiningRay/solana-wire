# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # SPL Token / Token-2022 instruction handling for the walker
      # (transfer, transfer_checked, mintTo, burn plus the extension
      # policy and mint resolution from token balances).
      module TokenInstructions
        # Self-contained constants: this module loads before the walker
        # includes it, and the values match InstructionWalker's.
        SPL_TOKEN = "spl-token"
        TOKEN_2022 = "spl-token-2022"
        TOKEN_PROGRAMS = [SPL_TOKEN, TOKEN_2022].freeze

        module_function

        def handle_token(program, type, info, path:, program_id:)
          token_program_id = program == TOKEN_2022 ? Addresses::TOKEN_2022_PROGRAM_ID : Addresses::TOKEN_PROGRAM_ID

          case type
          when "transfer", "transfer_checked"
            extract_token_transfer(program, type, info, path: path, program_id: program_id,
                                                        token_program_id: token_program_id)
          when "mintTo", "mintToChecked", "burn", "burnChecked"
            extract_mint_or_burn(type, info, path: path, program_id: program_id,
                                             token_program_id: token_program_id)
          else
            issue_unknown_layout(type, path: path, program_id: program_id)
          end
        end

        def extract_token_transfer(program, type, info, path:, program_id:, token_program_id:)
          return issue_unknown_layout(type, path: path, program_id: program_id) unless info.is_a?(Hash)

          amount = Amount.parse(info["amount"])
          return issue_unparseable("amount", path: path, program_id: program_id) if amount.nil?

          mint, decimals = resolve_mint_and_decimals(type, info, path: path)
          return unless mint # missing_context issue already emitted

          return if program == TOKEN_2022 && !extensions_clean?(mint, path: path)

          emit_token_transfer(program, type, info, path: path, program_id: program_id,
                                                   token_program_id: token_program_id,
                                                   mint: mint, amount: amount, decimals: decimals)
        end

        def emit_token_transfer(_program, type, info, path:, program_id:, token_program_id:, mint:, amount:, decimals:)
          emit_transfer(
            path: path,
            asset: mint,
            program_id: program_id,
            token_program_id: token_program_id,
            kind: type == "transfer" ? :transfer : :transfer_checked,
            source: info["source"],
            destination: info["destination"],
            source_owner: owner_of(info["source"]),
            destination_owner: owner_of(info["destination"]),
            amount: amount,
            decimals: decimals
          )
        end

        def extract_mint_or_burn(type, info, path:, program_id:, token_program_id:)
          return issue_unknown_layout(type, path: path, program_id: program_id) unless info.is_a?(Hash)

          amount = Amount.parse(info["amount"])
          return issue_unparseable("amount", path: path, program_id: program_id) if amount.nil?

          mint = info["mint"]
          unless mint.is_a?(String) && !mint.empty?
            return issue(:missing_context, path: path, program_id: program_id,
                                           detail: "mint absent for #{type}")
          end

          emit_mint_or_burn(type, info, path: path, program_id: program_id,
                                        token_program_id: token_program_id, mint: mint, amount: amount)
        end

        def emit_mint_or_burn(type, info, path:, program_id:, token_program_id:, mint:, amount:)
          kind = type.start_with?("mintTo") ? :mint_to : :burn
          emit_event(
            path: path, kind: kind, program_id: program_id,
            token_program_id: token_program_id, asset: mint, amount: amount,
            decimals: decimals_of(mint),
            payload: { authority: info["authority"], destination: info["destination"], source: info["source"] }
          )
        end
      end
    end
  end
end
