# frozen_string_literal: true

require_relative "wire/version"
require_relative "wire/errors"
require_relative "wire/parser/result"
require_relative "wire/codec/borsh"
require_relative "wire/on_curve"
require_relative "wire/addresses"
require_relative "wire/addresses/ata"
require_relative "wire/instructions"

module Solana
  # Wire-format toolkit for Solana: Borsh codec, instruction builders,
  # message serialization, and block/transaction parsing.
  #
  # M0.1 contract layer: typed errors (docs/ARCHITECTURE.md §3.6/§3.7) and
  # the Parser value-object contracts (§3.6). M1 adds the Codec::Borsh wire
  # primitives. Remaining layers land per docs/PLAN.md: M1 Addresses and
  # Instructions, M2 Message/Transaction/Signing, M3
  # Parser/RPC::ErrorClassifier, M4 Transport/RPC::Client.
  module Wire
  end
end
