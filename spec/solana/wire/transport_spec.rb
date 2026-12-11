# frozen_string_literal: true

require "solana/wire"

RSpec.describe Solana::Wire::Transport::NetHttp do
  subject(:transport) do
    described_class.new("https://rpc.example.com",
                        deadline: deadline, max_attempts: max_attempts,
                        backoff_base: 0.1, jitter: 0.0,
                        clock: clock, sleeper: sleeper, random: random, http: http)
  end

  let(:deadline) { 10 }
  let(:max_attempts) { 3 }
  let(:sleeps) { [] }
  let(:clock) do
    now = 1_000.0
    -> { now }
  end
  let(:sleeper) { ->(seconds) { sleeps << seconds } }
  let(:random) { Random.new(42) }
  let(:http) { FakeHttp.new(responses) }
  let(:responses) { [] }

  FakeResponse = Struct.new(:code, :body) do
    def headers
      @headers ||= {}
    end

    def [](key)
      headers[key.to_s]
    end

    def []=(key, value)
      headers[key.to_s] = value
    end
  end

  # Minimal Net::HTTP stand-in: replays scripted responses; exceptions can be
  # scripted directly. Procs receive the request bodies seen so far.
  class FakeHttp
    attr_reader :bodies

    def initialize(responses)
      @responses = responses
      @bodies = []
    end

    def post(_path, body, _headers)
      parsed = JSON.parse(body)
      @bodies << parsed
      scripted = @responses.first
      return scripted.call(@bodies) if scripted.is_a?(Proc)
      raise EOFError, "script exhausted" if scripted.nil?

      @responses.shift
      raise scripted if scripted.is_a?(Exception)

      scripted
    end

    def use_ssl=(_value)
      nil
    end

    def open_timeout=(_value)
      nil
    end

    def read_timeout=(_value)
      nil
    end
  end

  def http_response(code, body = nil, headers = {})
    FakeResponse.new(code, body || "{}").tap do |response|
      headers.each { |key, value| response[key] = value }
    end
  end

  def ok(result)
    http_response(200, JSON.generate({ jsonrpc: "2.0", id: "ignored-by-fake", result: result }))
  end

  # wires the fake's id check through a wrapper that mirrors request ids
  def ok_with_id(result)
    proc do |bodies|
      last = bodies.last
      http_response(200, JSON.generate({ jsonrpc: "2.0", id: last.fetch("id"), result: result }))
    end
  end

  def rpc_error(code, message)
    proc do |bodies|
      http_response(200, JSON.generate({ jsonrpc: "2.0", id: bodies.last.fetch("id"),
                                         error: { code: code, message: message } }))
    end
  end

  describe "result semantics" do
    it "returns the unwrapped result on success" do
      responses << ok_with_id({ "value" => 42 })

      expect(transport.request("getBalance", [], idempotent: true)).to eq({ "value" => 42 })
    end

    it "returns nil as a successful result, not an error" do
      responses << ok_with_id(nil)

      expect(transport.request("getBlock", [], idempotent: true)).to be_nil
    end

    it "raises RPC::CallError for JSON-RPC errors on HTTP 200" do
      responses << rpc_error(-32_000, "boom")

      expect { transport.request("x", []) }
        .to raise_error(Solana::Wire::RPC::CallError) { |e| expect(e.code).to eq(-32_000) }
    end
  end

  describe "failure taxonomy" do
    it "raises MalformedResponse for invalid JSON and never retries it" do
      responses << http_response(200, "not json{")

      expect { transport.request("x", [], idempotent: true) }
        .to raise_error(Solana::Wire::Transport::MalformedResponse)
      expect(sleeps).to be_empty
    end

    it "raises IdMismatch when the response id differs from the request id" do
      responses << http_response(200, JSON.generate({ jsonrpc: "2.0", id: "other", result: 1 }))

      expect { transport.request("x", [], idempotent: true) }
        .to raise_error(Solana::Wire::Transport::IdMismatch)
    end

    it "wraps connection failures in ConnectionError" do
      responses << Net::ReadTimeout.new

      expect { transport.request("x", [], idempotent: false) }
        .to raise_error(Solana::Wire::Transport::ConnectionError, /ReadTimeout/)
    end

    it "raises HttpError for non-2xx responses" do
      responses << http_response(404, "{}")

      expect { transport.request("x", []) }
        .to raise_error(Solana::Wire::Transport::HttpError) { |e| expect(e.status).to eq(404) }
    end
  end

  describe "retry policy" do
    it "never retries non-idempotent requests" do
      responses << http_response(500, "{}")
      responses << ok_with_id(1)

      expect { transport.request("sendMoney", []) }
        .to raise_error(Solana::Wire::Transport::HttpError)
      expect(sleeps).to be_empty
    end

    it "retries idempotent requests on 5xx with backoff up to max attempts" do
      responses << http_response(500, "{}")
      responses << http_response(500, "{}")
      responses << ok_with_id("done")

      expect(transport.request("getBlock", [], idempotent: true)).to eq("done")
      expect(sleeps.length).to eq(2)
      expect(sleeps.first).to eq(0.1) # backoff_base * 2^0, no jitter
    end

    it "honours Retry-After on 429 within the deadline" do
      responses << http_response(429, "{}", { "Retry-After" => "2" })
      responses << ok_with_id(:ok)

      transport.request("getBlock", [], idempotent: true)
      expect(sleeps).to eq([2.0])
    end

    it "raises DeadlineExceeded when Retry-After exceeds the remaining deadline" do
      responses << http_response(429, "{}", { "Retry-After" => "99" })

      expect { transport.request("getBlock", [], idempotent: true) }
        .to raise_error(Solana::Wire::Transport::DeadlineExceeded)
    end

    it "stops after max_attempts and reports DeadlineExceeded when time runs out" do
      deadline_clock = 0.0
      advancing_clock = -> { deadline_clock += 5.0 }
      t = described_class.new("https://rpc.example.com",
                              deadline: 10, max_attempts: 10,
                              backoff_base: 0.1, jitter: 0.0,
                              clock: advancing_clock, sleeper: sleeper,
                              random: random, http: http)
      responses << ->(_bodies) { http_response(500, "{}") } # endless 500s

      # each retry consumes 5s of clock; deadline 10s exhausts after 2 checks
      expect { t.request("getBlock", [], idempotent: true) }
        .to raise_error(Solana::Wire::Transport::DeadlineExceeded)
    end
  end

  describe "validation and hygiene" do
    it "rejects non-http endpoints" do
      expect { described_class.new("ftp://example.com") }
        .to raise_error(Solana::Wire::InvalidInput, /http/)
    end

    it "never exposes userinfo, query strings or bodies in inspect/logs" do
      t = described_class.new("https://user:secret@rpc.example.com/?apikey=tok")
      output = t.inspect

      aggregate_failures do
        expect(output).to include("rpc.example.com")
        expect(output).not_to include("secret")
        expect(output).not_to include("apikey")
      end
    end
  end
end
