module Carbs
  # Carbohydrate still to be absorbed, minute by minute (SPEC §4.8) — the COB
  # half of the on-board chart, and the same retrospective arithmetic as
  # Insulin::OnBoard.
  #
  # Absorption is linear across a fixed window: a meal is fully absorbed
  # ABSORPTION_MIN minutes after it was eaten, and the grams left at `t` are
  # `grams × (1 - t/window)`. Three hours is the common default (it is
  # Nightscout's own), and linear is the honest shape — real absorption depends
  # on fat, fibre, gastroparesis and the day, none of which this app knows.
  #
  # A fixed window rather than a fixed grams-per-hour rate, so a large meal
  # clears in the same three hours as a small one. That is the cruder of the
  # two models; it is also the one the chart is drawn from, and the curve is
  # there to show when carbs and insulin overlap, not to dose from.
  #
  # Carbs are read off any treatment carrying them, not off `kind: "carbs"`
  # alone: a meal bolus is a bolus that happens to have grams attached, and
  # `day_stats.carbs_g` counts it the same way.
  class OnBoard
    ABSORPTION_MIN = 180

    # The share of a meal still to absorb `minutes` after eating. Nothing is on
    # board before the meal; all of it is on board the minute it is eaten.
    def self.remaining(minutes)
      return 0.0 if minutes.negative? || minutes >= ABSORPTION_MIN
      1.0 - minutes.to_f / ABSORPTION_MIN
    end

    # How far back a day has to look for meals still absorbing at 00:00.
    def self.lookback_min = ABSORPTION_MIN

    def initialize(treatments, midnight:)
      @meals = treatments
                 .select { it.carbs? }
                 .map { [ ((it.occurred_at - midnight) / 60).round, it.carbs.to_f ] }
    end

    def any? = @meals.any?

    def grams_at(minute)
      @meals.sum { |at, grams| grams * self.class.remaining(minute - at) }
    end
  end
end
