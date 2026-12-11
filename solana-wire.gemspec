# frozen_string_literal: true

require_relative "lib/solana/wire/version"

Gem::Specification.new do |spec|
  spec.name = "solana-wire"
  spec.version = Solana::Wire::VERSION
  spec.authors = ["ShiningRay"]
  spec.email = ["shiningray@users.noreply.github.com"]

  spec.summary = "Solana wire-format toolkit: Borsh codec, instructions, messages, block/transaction parsing"
  spec.description = <<~DESC
    Pure-Ruby Solana toolkit extracted from production use: Borsh codec,
    instruction builders (System / SPL Token / Token-2022 / ATA), legacy and
    versioned message serialization, Ed25519 signing helpers, and a strict
    block/transaction parser validated against real-mainnet golden fixtures.
  DESC
  spec.homepage = "https://github.com/ShiningRay/solana-wire"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 4.0"

  # Ed25519 signing/verification (docs/PLAN.md M2: declared before M2 lands).
  spec.add_dependency "ed25519", "~> 1.4"

  spec.metadata["allowed_push_host"] = "https://rubygems.org"
  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb"] + ["LICENSE", "README.md", "CHANGELOG.md"]
  spec.require_paths = ["lib"]
end
