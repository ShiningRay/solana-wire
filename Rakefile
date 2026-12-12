# frozen_string_literal: true

require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

desc "Run the performance micro-benchmarks (benchmark-ips)"
task :bench do
  ruby "benchmark/bench_ips.rb"
end

desc "Run the scaling benchmarks (stdlib only)"
task "bench:scale" do
  ruby "benchmark/bench_scale.rb"
end

task default: :spec
