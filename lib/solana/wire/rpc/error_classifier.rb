# frozen_string_literal: true

module Solana
  module Wire
    module RPC
      # Pure JSON-RPC error classification (docs/ARCHITECTURE.md §3.7).
      #
      # Input: the parsed `error` Hash of a JSON-RPC response plus an explicit
      # request context. The classifier never touches the network, never
      # sleeps and never decides slot advancement - hosts own failover and
      # scan progression. The slot for SkippedSlot always comes from the
      # request context, never from the error message.
      module ErrorClassifier
        SKIPPED_SLOT_CODE = -32_007
        BLOCK_METHODS = %w[getBlock].freeze
        VERSION_PATTERNS = [
          /transaction version/i, /versioned transaction/i, /maxsupportedtransactionversion/i
        ].freeze
        UNAVAILABLE_PATTERNS = [
          /block not available/i, /block store/i, /behind me/i, /purged/i, /pruned/i
        ].freeze

        class Error < Wire::Error; end

        # The request context is required: skipped-slot classification is
        # only meaningful with the requested method and slot.
        class MissingContext < Error; end

        module_function

        # Returns a typed error instance for the classified error.
        def call(error, context:)
          raise InvalidInput, "classifier requires the error Hash" unless error.is_a?(Hash)
          raise InvalidInput, "classifier requires a request context Hash" unless context.is_a?(Hash)

          code = error["code"]
          message = error["message"].to_s

          return skipped_slot(context) if code == SKIPPED_SLOT_CODE
          return version_unsupported(error, context) if version_unsupported?(message)
          return BlockUnavailable.new(unavailable_message(error)) if block_unavailable?(message, context)

          CallError.new(code: code, message: message, data: error["data"])
        end

        def skipped_slot(context)
          method = context[:method] || context["method"]
          slot = context[:slot] || context["slot"]
          raise MissingContext, "skipped-slot classification requires the request method" unless method
          unless BLOCK_METHODS.include?(method)
            raise MissingContext,
                  "code #{SKIPPED_SLOT_CODE} outside block reads is not a skipped slot (method #{method.inspect})"
          end
          unless slot.is_a?(Integer)
            raise MissingContext, "skipped-slot classification requires the requested slot Integer"
          end

          SkippedSlot.new(slot: slot)
        end

        def version_unsupported?(message)
          VERSION_PATTERNS.any? { |pattern| pattern.match?(message) }
        end

        def version_unsupported(error, context)
          method = context[:method] || context["method"]
          if BLOCK_METHODS.include?(method) || method == "getTransaction"
            VersionUnsupported.new(error["message"].to_s)
          else
            CallError.new(code: error["code"], message: error["message"].to_s, data: error["data"])
          end
        end

        def block_unavailable?(message, context)
          method = context[:method] || context["method"]
          BLOCK_METHODS.include?(method) && UNAVAILABLE_PATTERNS.any? { |pattern| pattern.match?(message) }
        end

        def unavailable_message(error)
          "block unavailable: #{error['message']}"
        end
      end
    end
  end
end
