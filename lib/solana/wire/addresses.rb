# frozen_string_literal: true

require "digest"

module Solana
  module Wire
    # Base58 encoding, pubkey validation and Program Derived Address
    # derivation (docs/ARCHITECTURE.md §3.3).
    module Addresses
      class Error < Wire::Error; end

      # The string is not valid base58 or does not decode to 32 bytes.
      class InvalidAddress < Error; end

      # The string decodes to the right value but is not the canonical
      # encoding (defense-in-depth re-encode check).
      class NonCanonicalAddress < Error; end

      # More than MAX_SEEDS seeds were supplied.
      class MaxSeedsExceeded < Error; end

      # A seed exceeds MAX_SEED_LENGTH bytes.
      class MaxSeedLengthExceeded < Error; end

      # The derived candidate is on the Edwards25519 curve; Solana requires
      # program addresses to be off-curve.
      class SeedsPointOnCurve < Error; end

      # No off-curve candidate exists for any bump seed 255..0.
      class PdaNotFound < Error; end

      ALPHABET = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
      CHAR_TO_VALUE = ALPHABET.each_char.with_index.to_h.freeze
      PUBKEY_BYTES = 32

      MAX_SEEDS = 16
      MAX_SEED_LENGTH = 32
      PDA_MARKER = "ProgramDerivedAddress"

      SYSTEM_PROGRAM_ID = "11111111111111111111111111111111"
      TOKEN_PROGRAM_ID = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
      TOKEN_2022_PROGRAM_ID = "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"
      ASSOCIATED_TOKEN_PROGRAM_ID = "ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL"

      module_function

      # ---- base58 ------------------------------------------------------

      # bytes are big-endian (first byte is the most significant), matching
      # the output of base58_decode and raw pubkey digests.
      def base58_encode(bytes)
        bytes = bytes.b
        zeros = bytes.bytes.index { |byte| byte != 0 } || bytes.bytesize

        encode_int(bytes.bytes.reduce(0) { |acc, byte| (acc << 8) | byte }, 58, ALPHABET).prepend("1" * zeros)
      end

      def base58_decode(str)
        validate_base58!(str)

        zeros = str.index(/[^1]/) || str.length
        decoded = decode_int(str.each_char.reduce(0) { |acc, c| (acc * 58) + CHAR_TO_VALUE[c] }, 256)
        result = ("\x00" * zeros) + decoded
        return result.b if base58_encode(result) == str

        raise NonCanonicalAddress, "non-canonical base58 encoding"
      end

      # Generic integer -> base-N digit string with the given alphabet.
      def encode_int(value, base, alphabet)
        digits = +""
        while value.positive?
          value, rem = value.divmod(base)
          digits.prepend(alphabet[rem])
        end
        digits
      end

      # Integer -> big-endian byte string.
      def decode_int(value, base)
        bytes = +""
        until value.zero?
          value, rem = value.divmod(base)
          bytes.prepend(rem.chr)
        end
        bytes
      end

      def validate_base58!(str)
        # Empty strings are valid (they decode to zero bytes).
        return if str.is_a?(String) && str.each_char.all? { |c| CHAR_TO_VALUE.key?(c) }

        raise InvalidAddress, "invalid base58 string"
      end

      # Decodes a base58 string and enforces the 32-byte pubkey length.
      def decode_pubkey(str)
        decoded = base58_decode(str)
        return decoded.b if decoded.bytesize == PUBKEY_BYTES

        raise InvalidAddress, "pubkey must decode to #{PUBKEY_BYTES} bytes, got #{decoded.bytesize}"
      end

      def encode_pubkey(bytes)
        unless bytes.is_a?(String) && bytes.bytesize == PUBKEY_BYTES
          raise InvalidAddress, "pubkey must be #{PUBKEY_BYTES} raw bytes"
        end

        base58_encode(bytes)
      end

      # Validates a base58 pubkey string and returns its 32 raw bytes.
      def pubkey_bytes(str)
        decode_pubkey(str)
      end

      # ---- program derived addresses ----------------------------------

      # SHA256(seeds || program_id || "ProgramDerivedAddress"); rejects
      # on-curve candidates and validates seed count/length.
      def create_program_address(seeds:, program_id:)
        validate_seeds!(seeds)
        digest = Digest::SHA256.digest(seeds.join + pubkey_bytes(program_id) + PDA_MARKER)
        raise SeedsPointOnCurve, "derived address is on the Edwards25519 curve" if OnCurve.on_curve?(digest)

        base58_encode(digest)
      end

      def validate_seeds!(seeds)
        raise InvalidAddress, "seeds must be binary Strings" unless seeds.is_a?(Array) && seeds.all?(String)
        raise MaxSeedsExceeded, "too many seeds: #{seeds.length}" if seeds.length > MAX_SEEDS

        seeds.each_with_index do |seed, i|
          next if seed.bytesize <= MAX_SEED_LENGTH

          raise MaxSeedLengthExceeded, "seed #{i} is #{seed.bytesize} bytes (max #{MAX_SEED_LENGTH})"
        end
      end

      # Tries bump seeds 255..0 as an extra single-byte seed. Returns
      # [address, bump]; raises PdaNotFound only if every bump fails. Seed
      # count/length validation happens inside create_program_address.
      def find_program_address(seeds:, program_id:)
        255.downto(0) do |bump|
          address = create_program_address(seeds: seeds + [bump.chr], program_id: program_id)
          return [address, bump]
        rescue SeedsPointOnCurve
          next
        end
        raise PdaNotFound, "no off-curve address found for the given seeds"
      end
    end
  end
end
