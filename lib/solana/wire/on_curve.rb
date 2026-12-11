# frozen_string_literal: true

module Solana
  module Wire
    # Membership test on the Edwards25519 curve, used to reject on-curve PDA
    # candidates (Solana requires program addresses to be off-curve). Pure
    # Ruby with no native dependency; only the existence of a decompressed
    # x coordinate matters, so the sign bit is ignored.
    module OnCurve
      P = (1 << 255) - 19
      D = -121_665 * 121_666.pow(P - 2, P) % P
      SQRT_M1 = 2.pow((P - 1) / 4, P)

      module_function

      def on_curve?(bytes)
        return false unless bytes.is_a?(String) && bytes.bytesize == 32

        raw = bytes.b
        y = raw.bytes.each_with_index.sum { |byte, i| byte << (8 * i) }
        y &= (1 << 255) - 1 # drop the x sign bit
        return false if y >= P

        u = ((y * y) - 1) % P
        v = ((D * y * y) + 1) % P
        w = u * v.pow(P - 2, P) % P # u / v mod P

        x = w.pow((P + 3) / 8, P)
        return true if x * x % P == w

        x = x * SQRT_M1 % P
        x * x % P == w
      end
    end
  end
end
