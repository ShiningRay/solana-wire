# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Builds { token account address => {mint:, owner:, decimals:} } from
      # the transaction's own pre/post token balance entries. Raw amounts
      # stay raw; uiAmount is never read.
      module TokenAccounts
        module_function

        def index_for(transaction, account_keys)
          entries = transaction.dig("meta", "postTokenBalances") ||
                    transaction.dig("meta", "preTokenBalances") || []

          entries.each_with_object({}) do |balance, index|
            address = account_keys[balance.fetch("accountIndex")]
            next unless address

            decimals = balance.dig("uiTokenAmount", "decimals")
            index[address] ||= { mint: balance["mint"], owner: balance["owner"], decimals: decimals }
          end
        end
      end
    end
  end
end
