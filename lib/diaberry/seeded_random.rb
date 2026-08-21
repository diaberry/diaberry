module Diaberry
  # The prototype's `rng()` — mulberry32 — reproduced exactly, so a synthetic
  # day seeded with the same number looks the same in the app as it does in
  # prototype/dashboard.html. JavaScript's 32-bit integer semantics are the
  # whole reason this is not just Random.new(seed).
  class SeededRandom
    MASK = 0xFFFFFFFF

    def initialize(seed)
      @a = to_i32(seed)
    end

    def next_float
      @a = to_i32(@a + 0x6D2B79F5)
      t = imul(xor_shift(@a, 15), 1 | @a)
      t = to_i32(t + imul(xor_shift(t, 7), 61 | t)) ^ t
      to_u32(xor_shift(t, 14)) / 4294967296.0
    end
    alias rand next_float

    # The per-day seed the prototype uses: hash the day index.
    def self.for_day(index)
      new(to_u32_class(imul_class(index, 2654435761)) ^ 0x9E37)
    end

    def self.imul_class(a, b) = new(0).send(:imul, a, b)
    def self.to_u32_class(v) = v & MASK
    private_class_method :imul_class, :to_u32_class

    private

    def xor_shift(value, bits) = to_i32(to_u32(value) ^ (to_u32(value) >> bits))

    def imul(a, b) = to_i32((to_u32(a) * to_u32(b)) & MASK)

    def to_u32(value) = value & MASK

    def to_i32(value)
      v = value & MASK
      v >= 0x80000000 ? v - 0x100000000 : v
    end
  end
end
