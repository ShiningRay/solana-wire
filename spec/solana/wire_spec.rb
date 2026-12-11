# frozen_string_literal: true

RSpec.describe Solana::Wire do
  it "has a version" do
    expect(described_class::VERSION).to eq("0.1.0.pre")
  end

  it "exposes the module namespace" do
    expect(described_class).to be_a(Module)
  end
end
