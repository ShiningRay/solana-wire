# frozen_string_literal: true

# Scaling table (stdlib only): how parse cost grows with block size, and
# how message serialization grows with instruction count.
#
#   bundle exec rake bench:scale

require_relative "helpers"

W = BenchHelpers::W

def measure(label, iterations: 20)
  BenchHelpers.allocations_per_call { yield } # warmup + allocs
  GC.start
  t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  allocs = 0
  iterations.times do
    before = GC.stat(:total_allocated_objects)
    yield
    allocs += GC.stat(:total_allocated_objects) - before
  end
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  [label, (elapsed / iterations * 1000).round(3), allocs / iterations]
end

puts "parse_block scaling (synthetic legacy blocks, 1 system transfer per tx)"
puts format("%-12s %12s %12s", "transactions", "ms/block", "allocs/tx")
[1, 10, 50, 100].each do |n|
  block = BenchHelpers.synthetic_block(n)
  ctx = BenchHelpers.parse_context
  label, ms, allocs = measure("block_#{n}") { W::Parser.parse_block(block, context: ctx) }
  puts format("%-12s %12s %12s", n, ms, (allocs.to_f / n).round)
end

puts
puts "message serialize scaling (system transfer instructions)"
key = W::Signing::Key.from_seed("\x02" * 32)
payer = key.public_key_base58
[1, 5, 10, 20].each do |count|
  instructions = Array.new(count) do |i|
    W::Instructions::System.transfer(from: payer, to: BenchHelpers::WALLET_PUMP_ATA, lamports: 1000 + i)
  end
  label, ms, allocs = measure("msg_#{count}") do
    W::Message.legacy(payer: payer, instructions: instructions, recent_blockhash: BenchHelpers::BLOCKHASH).serialize
  end
  puts format("%-12s %12s %12s", "ix=#{count}", ms, allocs)
end
