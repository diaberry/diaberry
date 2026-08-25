module Insulin
  # Insulin still working, minute by minute (SPEC §4.8).
  #
  # This is Diaberry's own arithmetic over the doses Nightscout gave us. It
  # answers "how much was still in me at 3pm yesterday", never "how much is in
  # me now" — live IOB belongs to the AID system holding the insulin.
  #
  # It is a reconstruction, not the loop's own number. Nightscout does carry
  # that, in the `devicestatus` collection Trio/AAPS/Loop upload, but Diaberry
  # does not sync it (SPEC §4.8) — so this will not match what the pump app
  # showed, most of all because only boluses and SMBs are counted here and a
  # closed loop delivers much of its insulin as temp-basal deviation.
  #
  # The activity curve is the exponential-ish decay every open-source loop
  # draws: a dose is fully gone after DIA_MIN, and the fraction remaining at
  # `t` minutes is `(1 - t/DIA)^1.3`. The exponent is what bends the line — a
  # plain `1 - t/DIA` would clear insulin at a constant rate, which no insulin
  # does. Four hours is the usual duration quoted for the rapid analogues
  # (aspart, lispro, glulisine) and the default in Loop, AAPS and OpenAPS.
  #
  # These are constants, not settings. A per-user DIA is a real thing to want,
  # but it is a clinical number to get wrong, and the chart is a shape to read
  # rather than a dose to act on.
  class OnBoard
    DIA_MIN = 240
    CURVE_EXPONENT = 1.3

    # The share of a dose still on board `minutes` after it was given. A dose
    # not yet given is not on board; a dose given this minute is all of it.
    def self.remaining(minutes)
      return 0.0 if minutes.negative? || minutes >= DIA_MIN
      (1.0 - minutes.to_f / DIA_MIN)**CURVE_EXPONENT
    end

    # How far back a day has to look for doses that are still working at 00:00.
    def self.lookback_min = DIA_MIN

    # `midnight` is the start of the day being drawn, so a dose from the
    # evening before lands on a negative minute and decays into this day.
    def initialize(treatments, midnight:)
      @doses = treatments
                 .select { it.bolus? && it.insulin.to_f.positive? }
                 .map { [ ((it.occurred_at - midnight) / 60).round, it.insulin.to_f ] }
    end

    def any? = @doses.any?

    def units_at(minute)
      @doses.sum { |at, units| units * self.class.remaining(minute - at) }
    end
  end
end
