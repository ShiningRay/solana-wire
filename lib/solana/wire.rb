# frozen_string_literal: true

require_relative "wire/version"

module Solana
  # Wire-format toolkit for Solana: Borsh codec, instruction builders,
  # message serialization, and block/transaction parsing.
  #
  # M0 baseline: gem shell only. Layers land per docs/PLAN.md; the target
  # design is docs/ARCHITECTURE.md. Nothing beyond this module is
  # implemented yet — do not depend on it in production.
  module Wire
  end
end
