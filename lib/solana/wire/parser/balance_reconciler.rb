# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Reconciles pre/post SOL balance deltas against the extracted SOL
      # transfers plus the transaction fee (docs/ARCHITECTURE.md §3.6).
      #
      # Unexplained deltas (rent, system creates, closeAccount unwrapping,
      # multi-hop remnants) become an unattributable_balance issue plus an
      # unattributed_balance_change event - never a guessed Transfer. Failed
      # transactions (meta.err) reconcile nothing: their balances revert.
      # Pairing cannot loop: every account is checked once against its own
      # delta, so zero-diff and multi-hop cases always terminate.
      class BalanceReconciler
        attr_reader :issues, :events

        def initialize(transaction:, context:, account_keys:, transfers:, start_sequence: 0)
          @transaction = transaction
          @context = context
          @account_keys = account_keys
          @transfers = transfers
          @issues = []
          @events = []
          @sequence = start_sequence
          @signature = transaction.dig("transaction", "signatures", 0)
        end

        def reconcile
          meta = transaction["meta"] || {}
          return self if meta["err"]

          compare_deltas(meta)
          self
        end

        def compare_deltas(meta)
          expected = expected_deltas(meta)
          actual_deltas(meta).each do |pubkey, actual|
            residue = actual - expected[pubkey]
            next if residue.zero?

            issue(pubkey, residue)
            event(pubkey, residue)
          end
        end

        private

        attr_reader :transaction, :context, :account_keys, :transfers, :signature

        def actual_deltas(meta)
          pre = meta.fetch("preBalances")
          post = meta.fetch("postBalances")
          account_keys.each_with_index.to_h do |pubkey, index|
            [pubkey, post.fetch(index) - pre.fetch(index)]
          end
        end

        def expected_deltas(meta)
          expected = Hash.new(0)
          apply_transfer_deltas(expected)
          apply_fee(expected, meta["fee"])
          expected
        end

        def apply_transfer_deltas(expected)
          transfers.each do |transfer|
            next unless transfer.asset == "SOL"

            expected[transfer.source] -= transfer.amount
            expected[transfer.destination] += transfer.amount
          end
        end

        def apply_fee(expected, fee)
          return unless fee.is_a?(Integer) && !fee.zero?

          expected[account_keys.first] -= fee
        end

        def issue(pubkey, residue)
          @issues << Issue.new(
            code: :unattributable_balance,
            slot: context.slot,
            signature: signature,
            transaction_index: context.transaction_index || 0,
            instruction_path: [],
            program_id: nil,
            detail: "account #{pubkey} has unexplained SOL delta #{residue}"
          )
        end

        def event(pubkey, residue)
          @sequence += 1
          @events << Event.new(
            slot: context.slot,
            signature: signature,
            transaction_index: context.transaction_index || 0,
            instruction_path: [],
            event_sequence: @sequence,
            event_id: Parser.derive_event_id(signature: signature, instruction_path: [],
                                             event_sequence: @sequence),
            kind: :unattributed_balance_change,
            program_id: nil,
            token_program_id: nil,
            asset: "SOL",
            amount: residue.abs,
            decimals: InstructionWalker::NATIVE_DECIMALS,
            payload: { account: pubkey, delta: residue }
          )
        end
      end
    end
  end
end
