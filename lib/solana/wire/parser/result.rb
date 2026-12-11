# frozen_string_literal: true

require "digest"

module Solana
  module Wire
    # Parser contract layer (docs/ARCHITECTURE.md §3.6): stable event ids and
    # the value objects every parse result is built from. The parsing logic
    # itself lands in M3 per docs/PLAN.md.
    module Parser
      # Stable event identity (docs/ARCHITECTURE.md §3.6): derived from the
      # transaction signature, the outer/inner instruction path and the
      # 1-based event sequence inside the transaction. Hosts persist and
      # deduplicate on it; the gem keeps no global dedup state.
      def self.derive_event_id(signature:, instruction_path:, event_sequence:)
        raise ArgumentError, "signature must be a non-empty String" unless signature.is_a?(String) && !signature.empty?
        unless instruction_path.is_a?(Array) && instruction_path.all?(Integer)
          raise ArgumentError, "instruction_path must be an Array of Integers"
        end
        unless event_sequence.is_a?(Integer) && event_sequence.positive?
          raise ArgumentError, "event_sequence must be a positive Integer"
        end

        Digest::SHA256.hexdigest(
          "sw1:#{signature}:#{instruction_path.join('.')}:#{event_sequence}"
        )
      end

      # Issue severity levels. Only :error issues make a result incomplete;
      # :info issues record observations (unknown programs) without failing.
      ISSUE_LEVELS = %i[info error].freeze

      # Closed enum of issue codes for 0.1.0. Level is derived, not free-form.
      ISSUE_CODES = {
        unknown_program: :info,            # unrelated third-party program
        unknown_layout: :error,            # known funding program, unknown layout
        unparseable_amount: :error,        # amount missing/malformed
        unknown_extension: :error,         # Token-2022 extension not recognized
        value_semantic_extension: :error,  # extension that alters transfer semantics
        missing_context: :error,           # required prefetched context absent
        missing_inner_instructions: :error,
        unattributable_balance: :error     # diff cannot be uniquely attributed
      }.freeze

      TRANSFER_KINDS = %i[transfer transfer_checked].freeze
      EVENT_KINDS = %i[mint_to burn fee unattributed_balance_change].freeze

      # Construction guards shared by the contract value objects. Each guard
      # validates one member inside a kwargs hash and normalizes it in place,
      # so the Data classes stay declarative.
      module Guards
        module_function

        def integer!(attrs, key, min: nil, max: nil)
          value = attrs.fetch(key)
          raise ArgumentError, "#{key} must be an Integer" unless value.is_a?(Integer)
          raise ArgumentError, "#{key} must be >= #{min}" if min && value < min
          raise ArgumentError, "#{key} must be <= #{max}" if max && value > max

          value
        end

        def non_empty_string!(attrs, key)
          value = attrs.fetch(key)
          raise ArgumentError, "#{key} must be a non-empty String" unless value.is_a?(String) && !value.empty?

          value
        end

        def nullable_integer!(attrs, key, min: nil, max: nil)
          return nil if attrs.fetch(key).nil?

          integer!(attrs, key, min: min, max: max)
        end

        def integer_array!(attrs, key)
          value = attrs.fetch(key)
          raise ArgumentError, "#{key} must be an Array of Integers" unless value.is_a?(Array) && value.all?(Integer)

          attrs[key] = value.freeze
        end

        def typed_array!(attrs, key, element_class)
          value = attrs.fetch(key)
          unless value.is_a?(Array) && value.all?(element_class)
            raise ArgumentError, "#{key} must be an Array of #{element_class}"
          end

          attrs[key] = value.freeze
        end

        def enum_member!(attrs, key, allowed, label: nil)
          value = attrs.fetch(key)
          raise ArgumentError, "unknown #{label || key}: #{value.inspect}" unless allowed.include?(value)

          value
        end

        def frozen_map!(attrs, key)
          value = attrs.fetch(key)
          raise ArgumentError, "#{key} must be a Hash" unless value.is_a?(Hash)

          attrs[key] = value.freeze
        end

        # Shared transaction-localization guards: slot, indexes, sequence and
        # the outer/inner instruction path.
        def attribution!(attrs)
          integer!(attrs, :slot)
          integer!(attrs, :transaction_index, min: 0)
          integer!(attrs, :event_sequence, min: 1)
          integer_array!(attrs, :instruction_path)
        end

        def default_nil!(attrs, key)
          attrs[key] = nil unless attrs.key?(key)
        end
      end

      private_constant :Guards

      # One attributed observation or failure. All localization fields are
      # mandatory so strict failures never lose attribution.
      Issue = Data.define(
        :code, :slot, :signature, :transaction_index,
        :instruction_path, :program_id, :detail
      ) do
        def initialize(**attrs)
          Guards.enum_member!(attrs, :code, ISSUE_CODES, label: "issue code")
          Guards.integer!(attrs, :slot)
          Guards.integer!(attrs, :transaction_index, min: 0)
          Guards.integer_array!(attrs, :instruction_path)
          Guards.default_nil!(attrs, :detail) # only optional member
          super
        end

        def level
          ISSUE_CODES.fetch(code)
        end
      end

      # A fully attributed value transfer. Amounts are raw-unit Integers
      # (lamports for SOL, base units for tokens); decimals is 9 for SOL.
      # Instruction events keep per-instruction semantics: multi-hop routes
      # are never netted into a single Transfer.
      Transfer = Data.define(
        :slot, :signature, :transaction_index, :instruction_path,
        :event_sequence, :event_id, :asset, :program_id, :token_program_id,
        :transfer_kind, :source, :destination, :source_owner,
        :destination_owner, :amount, :decimals
      ) do
        def initialize(**attrs)
          Guards.enum_member!(attrs, :transfer_kind, TRANSFER_KINDS, label: "transfer kind")
          Guards.attribution!(attrs)
          Guards.integer!(attrs, :amount, min: 0)
          Guards.integer!(attrs, :decimals, min: 0, max: 255)
          Guards.non_empty_string!(attrs, :event_id)
          asset = Guards.non_empty_string!(attrs, :asset)
          raise ArgumentError, "SOL decimals must be 9" if asset == "SOL" && attrs.fetch(:decimals) != 9

          super
        end
      end

      # A meaningful non-transfer observation: mints, burns, fees,
      # unattributable balance changes. Never a substitute for a Transfer.
      Event = Data.define(
        :slot, :signature, :transaction_index, :instruction_path,
        :event_sequence, :event_id, :kind, :program_id, :token_program_id,
        :asset, :amount, :decimals, :payload
      ) do
        def initialize(**attrs)
          Guards.enum_member!(attrs, :kind, EVENT_KINDS, label: "event kind")
          Guards.attribution!(attrs)
          Guards.nullable_integer!(attrs, :amount, min: 0)
          Guards.nullable_integer!(attrs, :decimals, min: 0, max: 255)
          Guards.non_empty_string!(attrs, :event_id)
          Guards.non_empty_string!(attrs, :asset)
          Guards.frozen_map!(attrs, :payload)
          super
        end
      end

      # Parser output. complete? is the accounting-safety gate: only results
      # without any :error issue may be posted by host implementations;
      # non-strict results with error issues are observation-only.
      ParseResult = Data.define(:slot, :commitment, :transfers, :events, :issues) do
        def initialize(**attrs)
          Guards.integer!(attrs, :slot)
          Guards.non_empty_string!(attrs, :commitment)
          Guards.typed_array!(attrs, :transfers, Transfer)
          Guards.typed_array!(attrs, :events, Event)
          Guards.typed_array!(attrs, :issues, Issue)
          super
        end

        def complete?
          issues.none? { |issue| issue.level == :error }
        end

        def error_issues
          issues.select { |issue| issue.level == :error }
        end
      end
    end
  end
end
