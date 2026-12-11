# frozen_string_literal: true

module Solana
  module Wire
    module Codec
      # Typed errors for the Borsh codec layer. All inputs (including RPC
      # responses) are untrusted; decode failures are attributed.
      class Error < Wire::Error; end

      # Input ends before the declared value is fully read.
      class TruncatedInput < Error; end

      # A bool/option tag is neither 0 nor 1 (bool) / none-or-some (option).
      class InvalidTag < Error; end

      # An integer value is outside the range of its fixed-width type.
      class IntegerOutOfRange < Error; end

      # A decoded payload declares more bytes/elements than the input can
      # provide, or a declared length would over-allocate before validation.
      class LengthLimit < Error; end

      # Bytes remain after the declared schema was fully read.
      class TrailingBytes < Error; end

      # A string payload is not valid UTF-8.
      class InvalidUtf8 < Error; end

      # Borsh writer/reader with explicit little-endian integer layouts.
      #
      # No reflective schema DSL: instruction layouts are pinned explicitly
      # by the builders (docs/ARCHITECTURE.md §3.1); this codec only provides
      # the primitives.
      #
      #   bytes = Borsh.encode { |w| w.u32(1); w.string("π") }
      #   Borsh.decode(bytes) { |r| [r.u32, r.string] } # => [1, "π"]
      #
      # decode finishes with a trailing-bytes check by default.
      module Borsh
        U8_MAX = 0xff
        U16_MAX = 0xffff
        U32_MAX = 0xffff_ffff
        U64_MAX = 0xffff_ffff_ffff_ffff
        I64_MIN = -(2**63)
        I64_MAX = (2**63) - 1
        PUBKEY_BYTES = 32

        # Byte-accumulating writer. `encode` is the one-shot form.
        class Writer
          def initialize
            @parts = []
          end

          def bytes
            @parts.join
          end

          def u8(value)
            @parts << [checked_int(value, 0, U8_MAX)].pack("C")
            self
          end

          def u16(value)
            @parts << [checked_int(value, 0, U16_MAX)].pack("v")
            self
          end

          def u32(value)
            @parts << [checked_int(value, 0, U32_MAX)].pack("V")
            self
          end

          def u64(value)
            @parts << [checked_int(value, 0, U64_MAX)].pack("Q<")
            self
          end

          def i64(value)
            unless value.is_a?(Integer) && value.between?(I64_MIN, I64_MAX)
              raise IntegerOutOfRange, "i64 out of range: #{value.inspect}"
            end

            @parts << [value].pack("q<")
            self
          end

          def bool(value)
            raise InvalidTag, "bool must be true or false" unless [true, false].include?(value)

            @parts << (value ? "\x01" : "\x00")
            self
          end

          # 32 raw bytes, binary string.
          def pubkey(value)
            unless value.is_a?(String) && value.bytesize == PUBKEY_BYTES
              raise LengthLimit, "pubkey must be #{PUBKEY_BYTES} bytes"
            end

            @parts << value.b
            self
          end

          # Borsh Option<T>: nil => 0x00, present => 0x01 followed by the
          # encoded value.
          def option(value, &encoder)
            if value.nil?
              @parts << "\x00"
            else
              @parts << "\x01"
              encoder.call(value, self)
            end
            self
          end

          # Vec<T>: u32 LE length followed by the elements.
          def vec(elements, &encoder)
            raise InvalidInput, "vec requires an Array" unless elements.is_a?(Array)

            u32(elements.length)
            elements.each { |element| encoder.call(element, self) }
            self
          end

          # UTF-8 string with u32 LE byte length.
          def string(value)
            raise InvalidInput, "string requires a String" unless value.is_a?(String)
            unless value.encoding == Encoding::UTF_8 && value.valid_encoding?
              raise InvalidUtf8, "string must be valid UTF-8"
            end

            u32(value.b.bytesize)
            @parts << value.b
            self
          end

          # Fixed constant prefix (e.g. protocol markers).
          def fixed(value)
            @parts << value.b
            self
          end

          private

          def checked_int(value, min, max)
            unless value.is_a?(Integer) && value.between?(min, max)
              raise IntegerOutOfRange, "integer #{value.inspect} outside #{min}..#{max}"
            end

            value
          end
        end

        # Position-tracked reader over untrusted bytes.
        class Reader
          def initialize(bytes)
            @bytes = bytes.is_a?(String) ? bytes.b : raise(InvalidInput, "reader requires a binary String")
            @pos = 0
          end

          def remaining
            @bytes.bytesize - @pos
          end

          def eof?
            remaining.zero?
          end

          # Rejects trailing bytes after the declared schema. Called
          # automatically by Borsh.decode.
          def finish!
            return if eof?

            raise TrailingBytes, "#{remaining} unexpected trailing byte(s)"
          end

          def u8
            take(1).unpack1("C")
          end

          def u16
            take(2).unpack1("v")
          end

          def u32
            take(4).unpack1("V")
          end

          def u64
            take(8).unpack1("Q<")
          end

          def i64
            take(8).unpack1("q<")
          end

          def bool
            tag = u8
            return false if tag.zero?
            return true if tag == 1

            raise InvalidTag, "invalid bool tag: #{tag}"
          end

          def pubkey
            take(PUBKEY_BYTES)
          end

          # Option<T>: tag validated before any value is decoded.
          def option(&decoder)
            tag = u8
            return nil if tag.zero?
            raise InvalidTag, "invalid option tag: #{tag}" unless tag == 1

            decoder.call(self)
          end

          # Vec<T>: length validated against remaining bytes before any
          # element is decoded or allocated (each element takes >= 1 byte).
          def vec(&decoder)
            length = declared_length
            Array.new(length) { decoder.call(self) }
          end

          def string
            length = declared_length
            take(length).force_encoding(Encoding::UTF_8).tap do |str|
              raise InvalidUtf8, "decoded string is not valid UTF-8" unless str.valid_encoding?
            end
          end

          def fixed(expected)
            actual = take(expected.bytesize)
            return if actual == expected.b

            raise InvalidTag, "fixed prefix mismatch: #{actual.inspect} != #{expected.inspect}"
          end

          private

          def take(count)
            raise TruncatedInput, "need #{count} bytes, #{remaining} left" if remaining < count

            slice = @bytes.byteslice(@pos, count)
            @pos += count
            slice
          end

          # Length prefixes are validated before allocation: a declared
          # length larger than the remaining input can never be read.
          def declared_length
            length = u32
            raise LengthLimit, "declared length #{length} exceeds remaining #{remaining}" if length > remaining

            length
          end
        end

        module_function

        # One-shot encode. The block receives a Borsh::Writer.
        def encode
          writer = Writer.new
          yield writer
          writer.bytes
        end

        # One-shot decode with trailing-bytes rejection. The block receives a
        # Borsh::Reader and returns the decoded value(s).
        def decode(bytes)
          reader = Reader.new(bytes)
          result = yield reader
          reader.finish!
          result
        end
      end
    end
  end
end
