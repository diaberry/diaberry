module Insights
  module Rules
    # 16. What ten minutes in front of a meal is worth, in this person's own
    # numbers.
    #
    # Pre-bolusing is the most-repeated advice in type 1 and the least
    # evidenced for any one person. They have already run the experiment — it
    # is in the meals they happened to dose early against the ones they
    # happened to dose at the table.
    class DosingBeforeMeal < Base
      EARLY_MINUTES = 10
      PER_SIDE = 4
      GAP_MGDL = 27.0

      def call
        return nil unless context.counts_carbs?
        return nil if winner.nil?

        candidate(
          rank: (25 + gap / Glucose::Units::MGDL_PER_MMOL * 5).round,
          dot: :high,
          title: say(:title, slot_plural: Words.cap(Words.slot(winner, plural: true)),
                             d: fmt(gap), unit: unit,
                             a: Words.number(early.length), b: Words.number(late.length)),
          body: counterweight_line,
          ask: say(:ask, slot: Words.slot(winner), d: fmt(gap), unit: unit)
        )
      end

      # Both groups, early ones first: the comparison is the evidence, so both
      # sides of it are shown.
      def evidence
        return nil if winner.nil?
        rows = (early.reverse + late.reverse).map { row_for(it) }
        sources(:dosing_before_meal, rows, counter: counterweight_line,
                slot_plural: Words.cap(Words.slot(winner, plural: true)))
      end

      private

      # Every meal that moved something, by slot, split by when its bolus went
      # in. A meal with no bolus at all is in neither group: nothing was timed.
      def by_slot
        @by_slot ||= context.meals.filter_map { |meal|
          slot = context.slot_of(meal[:minute])
          minutes = slot && context.prebolus_minutes(meal)
          rise = minutes && context.meal_rise(meal)
          next if rise.nil?
          side = if minutes >= EARLY_MINUTES then :early
          elsif minutes <= 0 then :late
          end
          next if side.nil?
          meal.merge(slot: slot, side: side, rise: rise, minutes: minutes)
        }.group_by { it[:slot] }
      end

      def sides(slot) = by_slot.fetch(slot, []).group_by { it[:side] }

      def gap_for(slot)
        groups = sides(slot)
        a, b = groups[:early].to_a, groups[:late].to_a
        return nil if a.length < PER_SIDE || b.length < PER_SIDE
        Stats.median(b.map { it[:rise] }) - Stats.median(a.map { it[:rise] })
      end

      def winner
        return @winner if defined?(@winner)
        best = by_slot.keys.filter_map { |slot| gap_for(slot)&.then { [ slot, it ] } }
                      .max_by(&:last)
        @winner = best && best.last >= GAP_MGDL ? best.first : nil
      end

      def gap = @gap ||= gap_for(winner)

      def early = @early ||= sides(winner).fetch(:early, [])
      def late = @late ||= sides(winner).fetch(:late, [])

      # The counts are the lever, so there is nothing else to gate: this line is
      # the body and the grey line under the rows both (LOGIC §6.3).
      def counterweight_line
        counterweight(b: Words.number(late.length), v: fmt(Stats.median(late.map { peak_of(it) })),
                      unit: unit)
      end

      def row_for(meal)
        source_row(meal[:day],
                   note: note(:dosed, g: Words.grams(meal[:carbs]),
                              phrase: Words.dosing(meal[:minutes])),
                   meta: meta(:peak, v: fmt(peak_of(meal)), unit: unit),
                   focus: peak_reading(meal))
      end

      def peak_of(meal) = peak_reading(meal)&.dig(:value)

      def peak_reading(meal)
        context.readings.select { it[:at] > meal[:at] && it[:at] <= meal[:at] + 3.hours }
               .max_by { it[:value] }
      end
    end
  end
end
