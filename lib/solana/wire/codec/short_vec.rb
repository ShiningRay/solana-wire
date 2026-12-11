# frozen_string_literal: true

module Solana
  module Wire
    module Codec
      # Solana compact-u16 ("shortvec"): independent from Borsh, used for
      # signature counts, static account counts, instruction counts, account
      # indexes, data lengths and v0 ALT counts/indexes
      # (docs/ARCHITECTURE.md §3.2). 128 encodes as "80 01", not as the
      # Borsh u32 LE "80 00 00 00".
      module ShortVec
        MAX = 65_535 # u16
        CONTINUATION_BIT = 0x80
        VALUE_MASK = 0x7f

        class Error < Wire::Error; end

        # A declared value is outside 0..u16::MAX or not an Integer.
        class IntegerOutOfRange < Error; end

        # Input ends while a continuation bit still promises more bytes.
        class TruncatedInput < Error; end

        # Decoded value exceeds u16::MAX while more bytes are promised.
        class Overflow < Error; end

        # The encoding is not the canonical shortest form (e.g. "80 00" for 0).
        class NonCanonicalEncoding < Error; end

        module_function

        def encode(value)
          unless value.is_a?(Integer) && value.between?(0, MAX)
            raise IntegerOutOfRange, "shortvec value must be an Integer in 0..#{MAX}, got #{value.inspect}"
          end

          digits(value).pack("C*")
        end

        # Decodes a compact-u16 that must consume the whole input and be in
        # canonical (shortest) form. For partial consumption use the wire
        # builders' internal readers.
        def decode(bytes)
          raise InvalidInput, "shortvec decode requires a binary String" unless bytes.is_a?(String)

          decode_digits(bytes) || raise(TruncatedInput, "shortvec input ends with a continuation bit")
        end

        def check_canonical(value, bytes)
          raise Overflow, "shortvec value exceeds u16" if value > MAX
          raise NonCanonicalEncoding, "overlong shortvec encoding" if encode(value) != bytes

          value
        end

        # 7-bit digit groups, least significant first, continuation bit set
        # on every group except the last.
        def digits(value)
          bytes = []
          loop do
            byte = value & VALUE_MASK
            value >>= 7
            byte |= CONTINUATION_BIT if value.positive?
            bytes << byte
            break if value.zero?
          end
          bytes
        end

        # Returns the decoded value, or nil when the input ends on a
        # continuation bit. Raises Overflow while decoding beyond u16.
        def decode_digits(bytes)
          value = 0
          shift = 0
          bytes.each_byte do |byte|
            value |= (byte & VALUE_MASK) << shift
            return check_canonical(value, bytes) if byte.nobits?(CONTINUATION_BIT)

            shift += 7
            raise Overflow, "shortvec value exceeds u16" if value > MAX
          end
          nil
        end
      end
    end
  end
end
