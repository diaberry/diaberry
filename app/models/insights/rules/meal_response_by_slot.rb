module Insights
  module Rules
    # 15. The same carbs, answered differently at different times of day.
    #
    # Everybody with type 1 suspects this about their own breakfast. Nobody can
    # check it from a diary, because it needs every meal in the period divided
    # by the grams it carried. Only offered to somebody who logs carbs
    # (SPEC §4.8) — without grams there is no "for the same carbs".
    class MealResponseBySlot < Base
      MEALS_PER_SLOT = 6
      GAP_MGDL = 36.0
      LEVER_BOLUSES = 4
      PER = 50.0
      TWICE = 1.75
      THRICE = 2.75
      # The part of the day each meal belongs to, as `Context::DAY_WINDOWS` counts.
      PART = { breakfast: 1, lunch: 2, dinner: 3 }.freeze

      def call
        return nil unless context.counts_carbs?
        return nil if pair.nil?

        gap = med(top) - med(bottom)
        return nil if gap < GAP_MGDL

        candidate(
          rank: (25 + gap / Glucose::Units::MGDL_PER_MMOL * 5).round,
          dot: :high,
          joins: Words::EXPWIN[PART.fetch(top)],
          title: say(title_key, a_name: Words.cap(Words.slot(top)), b_name: Words.slot(bottom),
                                a: fmt(med(top)), b: fmt(med(bottom)), unit: unit),
          body: -> { body },
          ask: say(:ask, a_name: Words.slot(top), b_name: Words.slot(bottom),
                         a: fmt(med(top)), b: fmt(med(bottom)), unit: unit)
        )
      end

      # The slot's own meals, the biggest riser first, each with what it carried
      # and what went in for it.
      def evidence
        return nil if pair.nil?
        rows = risen[top].sort_by { -it[:per50] }.map { row_for(it) }
        sources(:meal_response_by_slot, rows, counter: counterweight_line,
                a_cap: Words.cap(Words.slot(top)))
      end

      private

      # The two slots far enough apart to be worth comparing: the one that rises
      # most against the one that rises least, both with enough meals behind
      # them to be more than a coincidence.
      def pair
        return @pair if defined?(@pair)
        slots = risen.select { |_, meals| meals.length >= MEALS_PER_SLOT }.keys
        @pair = slots.length < 2 ? nil : [ slots.max_by { med(it) }, slots.min_by { med(it) } ]
      end

      def top = pair.first
      def bottom = pair.last

      # Every meal that moved something, by slot, with how far it moved per
      # fifty grams — the only way two meals of different sizes compare.
      def risen
        @risen ||= context.meals.filter_map { |meal|
          slot = context.slot_of(meal[:minute])
          rise = slot && context.meal_rise(meal)
          next if rise.nil?
          meal.merge(slot: slot, rise: rise, per50: rise / meal[:carbs] * PER)
        }.group_by { it[:slot] }
      end

      def med(slot)
        @med ||= {}
        @med[slot] ||= Stats.median(risen[slot].map { it[:per50] })
      end

      def title_key
        ratio = med(bottom).zero? ? Float::INFINITY : med(top) / med(bottom)
        return :title_thrice if ratio >= THRICE
        ratio >= TWICE ? :title_twice : :title
      end

      # ---- the lever --------------------------------------------------------

      # What one of those meals actually looks like, so the number has a shape:
      # this many grams, this much insulin.
      def dosed = @dosed ||= risen[top].filter_map { context.meal_bolus(it) }

      def body
        return counterweight_line if dosed.length < LEVER_BOLUSES

        say(:body, a_name: Words.slot(top),
                   g: Words.grams(Stats.median(risen[top].map { it[:carbs] })),
                   u: Words.units(Stats.median(dosed.map { it[:units] })))
      end

      def counterweight_line
        counterweight(b_name: Words.cap(Words.slot(bottom)), b: fmt(med(bottom)), unit: unit,
                      n: Words.number(risen[bottom].length))
      end

      def row_for(meal)
        bolus = context.meal_bolus(meal)
        source_row(meal[:day],
                   note: note(:meal_rise, g: Words.grams(meal[:carbs]),
                              t: Words.clock(meal[:minute]), rise: fmt(meal[:rise]), unit: unit),
                   meta: bolus ? meta(:meal_bolus, u: Words.units(bolus[:units])) : meta(:no_bolus),
                   focus: context.meal_peak(meal))
      end
    end
  end
end
