# frozen_string_literal: true

require_relative "wire/version"
require_relative "wire/errors"
require_relative "wire/parser/result"
require_relative "wire/codec/borsh"
require_relative "wire/codec/short_vec"
require_relative "wire/on_curve"
require_relative "wire/addresses"
require_relative "wire/addresses/ata"
require_relative "wire/instructions"
require_relative "wire/signing"
require_relative "wire/message"
require_relative "wire/message/compiled"
require_relative "wire/message/compiler"
require_relative "wire/transaction"
require_relative "wire/rpc/error_classifier"
require_relative "wire/parser"
require_relative "wire/parser/context"
require_relative "wire/parser/amount"
require_relative "wire/parser/token_accounts"
require_relative "wire/parser/token_instructions"
require_relative "wire/parser/mint_resolution"
require_relative "wire/parser/emission"
require_relative "wire/parser/instruction_walker"
require_relative "wire/parser/balance_reconciler"
require_relative "wire/rpc/client"
require_relative "wire/transport"

module Solana
  # Wire-format toolkit for Solana: Borsh codec, instruction builders,
  # message serialization, and block/transaction parsing.
  #
  # Contract layer: typed errors (docs/ARCHITECTURE.md §3.6/§3.7) and the
  # Parser value-object contracts (§3.6). M1 delivered Codec::Borsh,
  # Addresses and Instructions; M2 delivers Codec::ShortVec, Message,
  # Transaction and Signing. Remaining layers land per docs/PLAN.md: M3
  # Parser/RPC::ErrorClassifier, M4 Transport/RPC::Client.
  module Wire
  end
end
