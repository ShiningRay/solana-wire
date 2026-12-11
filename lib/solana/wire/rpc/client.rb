# frozen_string_literal: true

module Solana
  module Wire
    module RPC
      # High-level read client over an injected Transport
      # (docs/ARCHITECTURE.md §3.8).
      #
      # Owns commitment/encoding parameter shaping, the read-version matrix
      # (§4.1) and the null/error semantics:
      #   getTransaction null -> NotFound
      #   getBlock null       -> BlockUnavailable
      #   explicit -32007 + getBlock request context -> SkippedSlot
      # Version negotiation: reads default to maxSupportedTransactionVersion
      # 1 so v1 transactions are never silently missed; omitted/0 reads are
      # upgraded to 1 exactly once on an explicit version-not-supported
      # error, keeping slot/signature and all other parameters. Reads already
      # requesting 1 are never retried - hosts switch nodes instead.
      class Client
        DEFAULT_VERSION = 1
        BLOCK_METHOD = "getBlock"
        TRANSACTION_METHOD = "getTransaction"

        class Error < Wire::Error; end

        attr_reader :transport

        def initialize(transport, commitment: "confirmed", logger: nil)
          unless transport.respond_to?(:request)
            raise InvalidInput, "client requires an injected transport responding to #request"
          end

          @transport = transport
          @commitment = commitment
          @logger = logger
        end

        def get_block(slot, commitment: @commitment, transaction_details: "full",
                      rewards: false, max_supported_transaction_version: DEFAULT_VERSION)
          opts = {
            encoding: "jsonParsed",
            commitment: commitment,
            transactionDetails: transaction_details,
            rewards: rewards,
            maxSupportedTransactionVersion: max_supported_transaction_version
          }
          read_block(slot, opts)
        rescue RPC::CallError => e
          raise classify(e, BLOCK_METHOD, slot)
        end

        def read_block(slot, opts)
          raw = read_with_version_negotiation(BLOCK_METHOD, slot, opts)
          raise BlockUnavailable, "block #{slot} is null" if raw.nil?

          raw
        end

        def get_transaction(signature, commitment: @commitment,
                            max_supported_transaction_version: DEFAULT_VERSION)
          opts = {
            encoding: "jsonParsed",
            commitment: commitment,
            maxSupportedTransactionVersion: max_supported_transaction_version
          }
          raw = read_with_version_negotiation(TRANSACTION_METHOD, signature, opts)
          raise NotFound, "transaction #{signature} not found" if raw.nil?

          raw
        rescue RPC::CallError => e
          raise classify(e, TRANSACTION_METHOD, nil)
        end

        private

        def request(method, params)
          log(:debug, "#{method} (#{params.length} params)")
          @transport.request(method, params, idempotent: true)
        end

        # Upgrades an omitted/0 version to 1 exactly once on an explicit
        # version-not-supported error; version-1 requests never retry.
        def read_with_version_negotiation(method, key, opts)
          begin
            return request(method, [key, opts])
          rescue RPC::CallError => e
            raise unless version_unsupported?(e)
            raise if opts[:maxSupportedTransactionVersion] == DEFAULT_VERSION
          end

          log(:warn, "#{method}: version not supported; single retry with version 1")
          request(method, [key, opts.merge(maxSupportedTransactionVersion: DEFAULT_VERSION)])
        end

        def version_unsupported?(error)
          classified = ErrorClassifier.call(
            { "code" => error.code, "message" => error.rpc_message, "data" => error.data },
            context: { method: error_method_context }
          )
          classified.is_a?(VersionUnsupported)
        rescue ErrorClassifier::MissingContext
          false
        end

        # The negotiation check runs before per-method classification; only
        # the version pattern matters, so any read method qualifies.
        def error_method_context
          TRANSACTION_METHOD
        end

        def classify(error, method, slot)
          ErrorClassifier.call(
            { "code" => error.code, "message" => error.rpc_message, "data" => error.data },
            context: { method: method, slot: slot }
          )
        rescue ErrorClassifier::MissingContext
          error
        end

        def log(level, message)
          return unless @logger.respond_to?(level)

          @logger.public_send(level, "[solana-wire] #{message}")
        end
      end
    end
  end
end
