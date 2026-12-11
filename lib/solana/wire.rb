# frozen_string_literal: true

require_relative "wire/version"
require_relative "wire/errors"
require_relative "wire/parser/result"

module Solana
  # Wire-format toolkit for Solana: Borsh codec, instruction builders,
  # message serialization, and block/transaction parsing.
  #
  # M0.1: contract layer only — typed errors (docs/ARCHITECTURE.md §3.6/§3.7)
  # and the Parser value-object contracts (§3.6). Functional layers land per
  # docs/PLAN.md: M1 Codec/Addresses/Instructions, M2 Message/Transaction/
  # Signing, M3 Parser/RPC::ErrorClassifier, M4 Transport/RPC::Client.
  module Wire
  end
end
