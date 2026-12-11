# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Walks one jsonParsed transaction and dispatches instructions to the
      # system/token handlers (docs/ARCHITECTURE.md §3.6). 0.1.0 models
      # system transfer plus SPL/Token-2022 transfer, transfer_checked,
      # mintTo(/Checked) and burn(/Checked); everything else falls through
      # to balance reconciliation (fail-closed).
      class InstructionWalker
        SYSTEM = "system"
        SPL_TOKEN = "spl-token"
        TOKEN_2022 = "spl-token-2022"
        ATA_PROGRAM = "spl-associated-token-account"
        COMPUTE_BUDGET = "compute-budget"
        KNOWN_PROGRAMS = [SYSTEM, SPL_TOKEN, TOKEN_2022, ATA_PROGRAM, COMPUTE_BUDGET].freeze
        # Some jsonParsed shapes leave the program name absent (e.g.
        # compute-budget instructions); fall back to the well-known ids.
        PROGRAM_IDS = {
          "ComputeBudget111111111111111111111111111111" => COMPUTE_BUDGET,
          Addresses::SYSTEM_PROGRAM_ID => SYSTEM,
          Addresses::TOKEN_PROGRAM_ID => SPL_TOKEN,
          Addresses::TOKEN_2022_PROGRAM_ID => TOKEN_2022,
          Addresses::ASSOCIATED_TOKEN_PROGRAM_ID => ATA_PROGRAM
        }.freeze
        NATIVE_DECIMALS = 9

        include TokenInstructions
        include MintResolution
        include Emission

        attr_reader :transfers, :events, :issues, :sequence

        def initialize(transaction:, context:, account_keys:)
          @transaction = transaction
          @context = context
          @account_keys = account_keys
          @transfers = []
          @events = []
          @issues = []
          @sequence = 0
          @signature = transaction.dig("transaction", "signatures", 0)
          @token_accounts = TokenAccounts.index_for(transaction, account_keys)
        end

        def walk
          message_instructions.each_with_index do |instruction, outer_index|
            handle(instruction, path: [outer_index])
            inner_for(outer_index).each_with_index do |inner, inner_index|
              handle(inner, path: [outer_index, inner_index])
            end
          end
          self
        end

        private

        attr_reader :transaction, :context, :signature, :token_accounts

        def message_instructions
          transaction.dig("transaction", "message", "instructions") || []
        end

        def inner_for(outer_index)
          groups = transaction.dig("meta", "innerInstructions") || []
          group = groups.find { |entry| entry["index"] == outer_index }
          group ? group.fetch("instructions") : []
        end

        def handle(instruction, path:)
          program = instruction["program"] || PROGRAM_IDS[instruction["programId"]]
          return dispatch_unknown(instruction, path) unless KNOWN_PROGRAMS.include?(program)
          return if [COMPUTE_BUDGET, ATA_PROGRAM].include?(program)

          dispatch(program, parsed_parts(instruction), instruction, path)
        end

        def dispatch_unknown(instruction, path)
          issue(:unknown_program, path: path, program_id: instruction["programId"],
                                  detail: "unrelated third-party program; inner instructions still parsed")
        end

        def parsed_parts(instruction)
          parsed = instruction["parsed"]
          parsed.is_a?(Hash) ? [parsed["type"], parsed["info"]] : [nil, nil]
        end

        def dispatch(program, type_info, instruction, path)
          type, info = type_info
          program_id = instruction["programId"]
          if program == SYSTEM
            handle_system(type, info, path: path, program_id: program_id)
          else
            handle_token(program, type, info, path: path, program_id: program_id)
          end
        end

        def owner_of(token_account)
          token_accounts[token_account]&.dig(:owner)
        end

        def handle_system(type, info, path:, program_id:)
          if type == "transfer" && info.is_a?(Hash)
            amount = Amount.parse(info["lamports"])
            return issue_unparseable("lamports", path: path, program_id: program_id) if amount.nil?

            emit_transfer(
              path: path,
              asset: "SOL",
              program_id: program_id,
              token_program_id: nil,
              kind: :transfer,
              source: info["source"],
              destination: info["destination"],
              source_owner: info["source"], # system accounts are self-owned
              destination_owner: info["destination"],
              amount: amount,
              decimals: NATIVE_DECIMALS
            )
          else
            issue_unknown_layout(type, path: path, program_id: program_id)
          end
        end
      end
    end
  end
end
