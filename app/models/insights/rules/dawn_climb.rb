module Insights
  module Rules
    # 6. The dawn phenomenon: higher at 8 am than at 4 am, every day.
    #
    # The rewrite (SPEC §9): the title carries the two numbers the body used to
    # hold, and says how often it happens rather than leaving "your mornings"
    # to mean all of them. The body answers the only question a person asks
    # about a dawn rise — was it something I ate, or something I did not do.
    class DawnClimb < Base
      def self.lane = :highs

      RISE_MGDL = 36.0 # 2.0 mmol/L
      EARLY_MINUTE = 4 * 60
      LATER_MINUTE = 8 * 60
      LEVER_MORNINGS = 5

      def call
        return nil unless early&.any? && later&.any?

        rise = later.median - early.median
        return nil if rise < RISE_MGDL
        # The medians are pooled across the period; a row needs one morning
        # measured at both ends. A climb nothing was measured on has nothing
        # to open and no mornings to count.
        return nil if climbed.empty?

        rise_mmol = rise / Glucose::Units::MGDL_PER_MMOL

        candidate(
          rank: (25 + rise_mmol * 5).round,
          dot: :high,
          window: "mornings",
          title: title,
          body: -> { body },
          ask: say(:ask, a: fmt(early.median), b: fmt(later.median), **between)
        )
      end

      # Every morning that actually climbed, biggest first. A day is only
      # counted when both ends of the climb were measured within half an hour
      # of four and eight — otherwise the rise is between two guesses.
      def evidence
        rows = climbed.map { |day, early, later, rise| row_for(day, early, later, rise) }
        sources(:dawn_climb, rows, counter: counterweight_line)
      end

      private

      NEAR = 30

      def early = @early ||= context.slots.at_minute(EARLY_MINUTE)
      def later = @later ||= context.slots.at_minute(LATER_MINUTE)

      def title
        key = climbed.length.to_f / measured_mornings.length >= 0.5 ? :title : :title_fallback
        say(key, a: fmt(early.median), b: fmt(later.median), **ends,
                 k: Words.number(climbed.length), n: Words.number(measured_mornings.length))
      end

      # The two hours the climb is measured between, in the reader's clock
      # (SPEC §4.9): "at 4 am … by 8 am", and "between 4 and 8 am" with the
      # meridiem said once.
      def ends = { early: Words.hour(EARLY_MINUTE / 60), later: Words.hour(LATER_MINUTE / 60) }

      def between
        from, to = Clock.hour_pair(EARLY_MINUTE / 60, LATER_MINUTE / 60)
        { from: from, to: to }
      end

      # ---- the lever --------------------------------------------------------

      # A climb with nothing eaten and no insulin given in front of it is the
      # body's own doing, which is the answer worth having.
      def clean
        @clean ||= climbed.select { untouched?(it.first) }
      end

      def untouched?(day)
        dawn = (Thresholds::CLEAN_DAWN_FROM...Thresholds::CLEAN_DAWN_TO)
        carbs = context.carb_entries.any? { it[:day] == day && dawn.cover?(it[:minute]) }
        insulin = context.boluses.any? do |bolus|
          bolus[:day] == day && !bolus[:automatic] && dawn.cover?(bolus[:minute])
        end
        !carbs && !insulin
      end

      def gate_met?
        climbed.length >= LEVER_MORNINGS && clean.length.to_f / climbed.length >= 0.5
      end

      def body
        return counterweight_line unless gate_met?
        # Both counts are mid-sentence now that the sentence names them.
        say(:body, k: Words.number(clean.length), n: Words.number(climbed.length))
      end

      def counterweight_line
        counterweight(measured_mornings.length - climbed.length)
      end

      # ---- the mornings -----------------------------------------------------

      def measured_mornings
        @measured_mornings ||= context.readings_by_day.filter_map do |day, readings|
          from = nearest(readings, EARLY_MINUTE)
          to = nearest(readings, LATER_MINUTE)
          next if from.nil? || to.nil?
          [ day, from, to, to[:value] - from[:value] ]
        end
      end

      def climbed
        @climbed ||= measured_mornings.select { |_, _, _, rise| rise >= RISE_MGDL }
                                      .sort_by { |day, _, _, rise| [ -rise, -day.jd ] }
      end

      def nearest(readings, minute)
        readings.select { (it[:minute] - minute).abs <= NEAR }
                .min_by { |r| [ (r[:minute] - minute).abs, r[:minute] ] }
      end

      def row_for(day, from, to, rise)
        source_row(day, note: note(:dawn, a: fmt(from[:value]), b: fmt(to[:value]), **ends),
                   meta: meta(:up_by, d: fmt(rise), unit: unit), focus: to)
      end
    end
  end
end
