# frozen_string_literal: true

module Solana
  module Wire
    module Parser
      # Raw-unit Integer amount parsing (docs/ARCHITECTURE.md §7.5): JSON
      # Integers or decimal Strings only. Floats, negatives, non-canonical
      # numbers and u64 overflow are rejected.
      module Amount
        MAX = Codec::Borsh::U64_MAX

        module_function

        # Returns the Integer amount, or nil when unparseable (caller emits
        # an unparseable_amount issue).
        def parse(raw)
          case raw
          when Integer
            raw if raw.between?(0, MAX)
          when String
            parse_string(raw)
          end
        end

        def parse!(raw)
          parse(raw) || raise(Codec::IntegerOutOfRange,
                              "amount must be a u64 Integer or decimal String: #{raw.inspect}")
        end

        def parse_string(raw)
          return nil if raw.empty?
          return nil unless raw.match?(/\A\d+\z/)

          value = raw.to_i
          value if value <= MAX
        end
      end
    end
  end
end
