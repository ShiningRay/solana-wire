# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"

module Solana
  module Wire
    module Transport
      class Error < Wire::Error; end

      # Connection refused/reset or connect/read timeout.
      class ConnectionError < Error; end

      # Non-2xx HTTP response (429 after deadline exhaustion, 5xx, others).
      class HttpError < Error
        attr_reader :status, :retry_after

        def initialize(status, retry_after: nil, message: nil)
          @status = status
          @retry_after = retry_after
          super(message || "http status #{status}")
        end
      end

      # HTTP 200 whose body is not valid JSON or has no id.
      class MalformedResponse < Error; end

      # HTTP 200 whose response id does not match the request id.
      class IdMismatch < Error; end

      # Retry-After (or backoff) exceeds the remaining total deadline.
      class DeadlineExceeded < Error; end

      # Default JSON-RPC transport over Net::HTTP
      # (docs/ARCHITECTURE.md §3.8).
      #
      # request(method, params, idempotent: false) returns the unwrapped
      # `result` (which may be nil); JSON-RPC errors surface as
      # RPC::CallError. Generic requests never retry: only explicitly
      # idempotent reads are retried on 429/5xx/connection/read timeouts,
      # within the total deadline and up to max_attempts, with exponential
      # backoff plus jitter and Retry-After honoured. Proxy environment
      # variables are ignored; inject proxy configuration explicitly.
      # Logs never contain credentials, query strings or request bodies.
      class NetHttp
        DEFAULTS = {
          open_timeout: 5,
          read_timeout: 30,
          deadline: 60,
          max_attempts: 3,
          backoff_base: 0.2,
          jitter: 0.5
        }.freeze

        attr_reader :endpoint

        def initialize(endpoint, timeout: nil, open_timeout: DEFAULTS[:open_timeout],
                       read_timeout: DEFAULTS[:read_timeout], deadline: DEFAULTS[:deadline],
                       max_attempts: DEFAULTS[:max_attempts], backoff_base: DEFAULTS[:backoff_base],
                       jitter: DEFAULTS[:jitter], clock: nil, sleeper: nil, random: nil,
                       logger: nil, http: nil)
          uri = URI.parse(endpoint.to_s)
          raise InvalidInput, "transport endpoint must be http(s)" unless %w[http https].include?(uri.scheme)

          @uri = uri
          @open_timeout = open_timeout
          @read_timeout = timeout || read_timeout
          @deadline = deadline
          @max_attempts = max_attempts
          @backoff_base = backoff_base
          @jitter = jitter
          @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
          @sleeper = sleeper || ->(seconds) { sleep(seconds) }
          @random = random || Random
          @logger = logger
          @http = http # injectable for tests; built lazily otherwise
        end

        def request(method, params, idempotent: false)
          attempts = 0
          started = clock.call

          loop do
            attempts += 1
            begin
              return post_and_parse(method, params)
            rescue ConnectionError, HttpError => e
              raise unless idempotent && attempts < max_attempts

              sleeper.call(retry_delay(e, attempts, started: started))
              log(:warn, "retry #{attempts}/#{max_attempts} after backoff (#{e.class})")
            end
          end
        end

        def inspect
          "#<#{self.class.name} #{sanitized_endpoint}>"
        end

        private

        attr_reader :uri, :open_timeout, :read_timeout, :deadline, :max_attempts,
                    :backoff_base, :jitter, :clock, :sleeper, :random, :logger

        def post_and_parse(method, params)
          id = SecureRandom.uuid
          response = http_response(method, params, id)
          status = response.code.to_i
          raise HttpError.new(status, retry_after: response["Retry-After"]) unless status.between?(200, 299)

          envelope = parse_json(response.body)
          verify_id!(envelope, id)
          raise_json_error!(envelope)

          envelope["result"]
        end

        def http_response(method, params, id)
          body = JSON.generate({ jsonrpc: "2.0", id: id, method: method, params: params })
          begin
            http.post(uri.request_uri, body, "Content-Type" => "application/json")
          rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED,
                 Errno::ECONNRESET, IOError, OpenSSL::SSL::SSLError => e
            # IOError covers EOFError subclasses
            raise ConnectionError, "#{e.class}: #{e.message}"
          end
        end

        def http
          @http ||= begin
            connection = @http || Net::HTTP.new(uri.host, uri.port)
            connection.use_ssl = uri.scheme == "https"
            connection.open_timeout = open_timeout
            connection.read_timeout = read_timeout
            connection
          end
        end

        def parse_json(body)
          JSON.parse(body)
        rescue JSON::ParserError, TypeError
          raise MalformedResponse, "response body is not valid JSON"
        end

        def verify_id!(envelope, id)
          return if envelope.is_a?(Hash) && envelope["id"] == id
          return unless envelope.is_a?(Hash) && envelope.key?("id")

          raise IdMismatch, "response id #{envelope['id'].inspect} does not match the request id"
        end

        def raise_json_error!(envelope)
          error = envelope["error"]
          return unless error

          raise RPC::CallError.new(code: error["code"], message: error["message"].to_s, data: error["data"])
        end

        def retry_delay(error, attempts, started:)
          left = deadline - (clock.call - started)
          raise DeadlineExceeded, "deadline exhausted after #{attempts} attempt(s)" if left <= 0

          delay = retry_after_of(error) || backoff_for(attempts)
          delay += delay * jitter * random.rand
          raise DeadlineExceeded, "retry delay #{delay.round(3)}s exceeds remaining deadline" if delay > left

          delay
        end

        def backoff_for(attempts)
          backoff_base * (2**(attempts - 1))
        end

        def retry_after_of(error)
          value = error.respond_to?(:retry_after) ? error.retry_after : nil
          value&.to_f
        end

        def log(level, message)
          return unless logger.respond_to?(level)

          logger.public_send(level, "[solana-wire] #{sanitized_endpoint} #{message}")
        end

        def sanitized_endpoint
          port = uri.port == uri.default_port ? "" : ":#{uri.port}"
          "#{uri.scheme}://#{uri.host}#{port}"
        end
      end
    end
  end
end
