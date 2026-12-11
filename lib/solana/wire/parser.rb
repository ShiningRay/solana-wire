# frozen_string_literal: true

module Solana
  module Wire
    # Block/transaction parser over JSON-RPC success results
    # (docs/ARCHITECTURE.md §3.6).
    #
    # Inputs are the `result` Hash only - never a full envelope, never a
    # network handle. Encoding is jsonParsed only: raw `json`/base64
    # transaction-level input raises UnsupportedEncoding without guessing.
    # The same input and value context always produce the same result; the
    # parser performs no IO, logging or sleeping and keeps no global state.
    #
    # strict: true raises ParseError with all attributed issues (per
    # transaction for parse_transaction, for the whole block with all
    # context for parse_block). strict: false returns a ParseResult whose
    # complete? reports accounting safety; such results are observation-only
    # and must not be posted.
    module Parser
      SUPPORTED_VERSIONS = ["legacy", 0, 1].freeze

      module_function

      # Parses a getBlock jsonParsed result into a ParseResult.
      def parse_block(result, context:, strict: false)
        ctx = Context.wrap(context)
        validate_block_result!(result)

        finish(strict, ctx, merge_transactions(result, ctx))
      end

      def merge_transactions(result, ctx)
        merged = { transfers: [], events: [], issues: [] }
        result.fetch("transactions").each_with_index do |transaction, index|
          parsed = parse_transaction(transaction, context: ctx.for_transaction(index), strict: false)
          merged[:transfers].concat(parsed.transfers)
          merged[:events].concat(parsed.events)
          merged[:issues].concat(parsed.issues)
        end
        merged
      end

      # Parses one jsonParsed transaction result (a getBlock entry or a
      # getTransaction result) into a ParseResult.
      def parse_transaction(transaction, context:, strict: false)
        ctx = Context.wrap(context)
        validate_transaction!(transaction)
        return empty_result(ctx) if transaction.fetch("meta")["err"] # failed txs produce nothing valid

        finish(strict, ctx, extract(transaction, ctx))
      end

      def empty_result(ctx)
        ParseResult.new(slot: ctx.slot, commitment: ctx.commitment, transfers: [], events: [], issues: [])
      end

      # ---- input boundary ---------------------------------------------

      def validate_block_result!(result)
        raise InvalidInput, "parse_block requires the JSON-RPC result Hash" unless result.is_a?(Hash)
        if result.key?("jsonrpc") || result.key?("id")
          raise InvalidInput, "parse_block takes the result Hash, not the full envelope"
        end
        return if result["transactions"].is_a?(Array)

        raise InvalidInput, "block result has no transactions array"
      end

      def validate_transaction!(transaction)
        validate_result_hash!(transaction)
        message = transaction.dig("transaction", "message")
        raise InvalidInput, "transaction result has no message" unless message.is_a?(Hash)

        validate_version!(transaction["version"])
        validate_account_keys!(message["accountKeys"])
      end

      def validate_result_hash!(transaction)
        return if transaction.is_a?(Hash) && !transaction.key?("jsonrpc") && !transaction.key?("id")

        raise InvalidInput, "parse_transaction requires the result Hash, not the full envelope"
      end

      def validate_version!(version)
        return if SUPPORTED_VERSIONS.include?(version)

        raise UnsupportedVersion, "transaction version #{version.inspect} is outside the 0.1.0 read matrix"
      end

      def validate_account_keys!(keys)
        raise InvalidInput, "transaction message has no account keys" unless keys.is_a?(Array) && !keys.empty?
        return if keys.first.is_a?(Hash)

        raise UnsupportedEncoding, "raw json encoding detected; only jsonParsed is supported"
      end

      # Full account list: static keys first, then ALT-loaded accounts
      # (writable, readonly) - the wire order token balance indexes refer to.
      def parsed_account_keys(transaction)
        static = transaction.dig("transaction", "message", "accountKeys").map { |key| key.fetch("pubkey") }
        loaded = transaction.dig("meta", "loadedAddresses") || {}
        static + (loaded["writable"] || []) + (loaded["readonly"] || [])
      end

      # ---- extraction -------------------------------------------------

      def extract(transaction, ctx)
        account_keys = parsed_account_keys(transaction)
        walker = InstructionWalker.new(transaction: transaction, context: ctx, account_keys: account_keys).walk
        reconciliation = BalanceReconciler.new(
          transaction: transaction, context: ctx, account_keys: account_keys,
          transfers: walker.transfers, start_sequence: walker.sequence
        ).reconcile

        {
          transfers: walker.transfers,
          events: walker.events + reconciliation.events,
          issues: walker.issues + reconciliation.issues
        }
      end

      def finish(strict, ctx, parts)
        result = ParseResult.new(slot: ctx.slot, commitment: ctx.commitment, **parts)
        raise ParseError.new(issues: result.error_issues) if strict && !result.complete?

        result
      end
    end
  end
end
