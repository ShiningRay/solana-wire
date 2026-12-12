# frozen_string_literal: true

source "https://rubygems.org"

gemspec

group :development, :test do
  gem "rake"
  gem "rspec"
  gem "rubocop"
  # curve-membership cross-check for the pure-Ruby OnCurve module; becomes a
  # gemspec runtime dependency in M2 (docs/PLAN.md).
  gem "ed25519"
end

group :bench do
  gem "benchmark-ips"
end
