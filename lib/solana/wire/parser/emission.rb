# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Emission helpers included by the walker: builds attributed
      # Transfer/Event value objects (derived event ids, 1-based sequences)
      # and attributed Issue records.
      module Emission
        def emit_transfer(path:, asset:, program_id:, token_program_id:, kind:, source:, destination:,
                          source_owner:, destination_owner:, amount:, decimals:)
          @sequence += 1
          @transfers << Transfer.new(
            slot: context.slot,
            signature: signature,
            transaction_index: context.transaction_index || 0,
            instruction_path: path,
            event_sequence: @sequence,
            event_id: Parser.derive_event_id(signature: signature, instruction_path: path, event_sequence: @sequence),
            asset: asset,
            program_id: program_id,
            token_program_id: token_program_id,
            transfer_kind: kind,
            source: source,
            destination: destination,
            source_owner: source_owner,
            destination_owner: destination_owner,
            amount: amount,
            decimals: decimals
          )
        end

        def emit_event(path:, kind:, program_id:, token_program_id:, asset:, amount:, decimals:, payload:)
          @sequence += 1
          @events << Event.new(
            slot: context.slot,
            signature: signature,
            transaction_index: context.transaction_index || 0,
            instruction_path: path,
            event_sequence: @sequence,
            event_id: Parser.derive_event_id(signature: signature, instruction_path: path, event_sequence: @sequence),
            kind: kind,
            program_id: program_id,
            token_program_id: token_program_id,
            asset: asset,
            amount: amount,
            decimals: decimals,
            payload: payload
          )
        end

        def issue(code, path:, program_id: nil, detail: nil)
          @issues << Issue.new(
            code: code,
            slot: context.slot,
            signature: signature,
            transaction_index: context.transaction_index || 0,
            instruction_path: path,
            program_id: program_id,
            detail: detail
          )
        end

        def issue_unknown_layout(type, path:, program_id:)
          issue(:unknown_layout, path: path, program_id: program_id,
                                 detail: "known funding program, unmodelled instruction type #{type.inspect}")
        end

        def issue_unparseable(field, path:, program_id:)
          issue(:unparseable_amount, path: path, program_id: program_id, detail: "#{field} not a u64 raw amount")
        end
      end
    end
  end
end
