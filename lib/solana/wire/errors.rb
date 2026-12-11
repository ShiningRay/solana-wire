# frozen_string_literal: true

require "digest"

module Solana
  module Wire
    # Base class for every typed error raised by this gem.
    class Error < StandardError; end

    # Input is structurally invalid: not a Hash, missing required structure,
    # or malformed in a way that is independent of wire encoding.
    class InvalidInput < Error; end

    # Transaction/block encoding is not jsonParsed (raw `json`/base64 input,
    # or a declared non-parsed encoding). Never guessed or downgraded.
    class UnsupportedEncoding < Error; end

    # A transaction/block declares a numeric version outside the 0.1.0 read
    # matrix (unknown version number). Never interpreted as v0/v1.
    class UnsupportedVersion < Error; end

    # A successful RPC response violates its request contract: e.g. the
    # response version is outside the allowed set of the request parameter.
    class InvalidResponse < Error; end

    # strict-mode parser failure. Carries the attributed issues so callers
    # never see a partially attributed result. Failure granularity:
    # parse_transaction rejects the transaction, parse_block rejects the block.
    class ParseError < Error
      attr_reader :issues

      def initialize(message = nil, issues: [])
        @issues = issues.freeze
        super(message || default_message)
      end

      private

      def default_message
        codes = issues.map(&:code).uniq.join(",")
        details = issues.filter_map do |issue|
          "sig=#{issue.signature} path=#{issue.instruction_path.inspect} program=#{issue.program_id}"
        end.first
        "strict parse failed (#{codes || 'unknown'})#{" #{details}" if details}"
      end
    end

    # Pure classification result errors (docs/ARCHITECTURE.md §3.7) plus the
    # typed null-mapping errors of RPC::Client (§3.8). Classifiers never
    # touch the network and never authorize slot advancement by themselves.
    module RPC
      class Error < Wire::Error; end

      # getTransaction returned null for an existing-lookup read.
      class NotFound < Error; end

      # getBlock returned null, or the node reports the block as unavailable
      # / outside its history. Host decides failover or retry timing.
      class BlockUnavailable < Error; end

      # Only the explicit -32007 code plus getBlock request context maps
      # here. slot comes from the request params, never from the message.
      # Classification alone does not authorize slot advancement.
      class SkippedSlot < Error
        REASON_SKIPPED_OR_MISSING = :skipped_or_missing

        attr_reader :slot, :reason

        def initialize(slot:, reason: REASON_SKIPPED_OR_MISSING)
          unless reason == REASON_SKIPPED_OR_MISSING
            raise ArgumentError, "unknown skipped slot reason: #{reason.inspect}"
          end
          raise ArgumentError, "slot must be an Integer" unless slot.is_a?(Integer)

          @slot = slot
          @reason = reason
          super("slot #{slot} was skipped or missing")
        end
      end

      # The transaction version is not supported by the request parameter
      # (pure classification; version upgrade retries are RPC::Client/host
      # behavior, not classifier behavior).
      class VersionUnsupported < Error; end

      # The node itself cannot serve the requested version parameter value
      # (e.g. does not accept maxSupportedTransactionVersion: 1). Hosts must
      # switch nodes, never silently downgrade.
      class VersionCapabilityUnsupported < Error; end

      # A plain JSON-RPC error response. Keeps code/message/data plus a
      # sanitized request context; no retry decision is attached.
      class CallError < Error
        attr_reader :code, :rpc_message, :data

        def initialize(code:, message:, data: nil)
          raise ArgumentError, "code must be an Integer" unless code.is_a?(Integer)

          @code = code
          @rpc_message = message
          @data = data
          super("rpc error #{code}: #{message}")
        end
      end
    end
  end
end
