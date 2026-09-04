module Insights
  module Rules
    # 6. The dawn phenomenon: higher at 8 am than at 4 am, every day.
    class DawnClimb < Base
      RISE_MGDL = 36.0 # 2.0 mmol/L
      EARLY_MINUTE = 4 * 60
      LATER_MINUTE = 8 * 60

      def call
        early = context.slots.at_minute(EARLY_MINUTE)
        later = context.slots.at_minute(LATER_MINUTE)
        return nil unless early&.any? && later&.any?

        rise = later.median - early.median
        return nil if rise < RISE_MGDL

        rise_mmol = rise / Glucose::Units::MGDL_PER_MMOL

        candidate(
          rank: (25 + rise_mmol * 5).round,
          dot: :high,
          window: "mornings",
          title: "Your mornings start with a climb.",
          body: "Typically #{fmt(early.median)} at 4 am, #{fmt(later.median)} by 8 am.",
          ask: "My glucose climbs from #{fmt(early.median)} to #{fmt(later.median)} between " \
               "4 and 8 am. Is this dawn phenomenon, and should we adjust my basal?"
        )
      end

      # Every morning that actually climbed, biggest first. A day is only
      # counted when both ends of the climb were measured within half an hour
      # of four and eight — otherwise the rise is between two guesses.
      def evidence
        mornings = measured_mornings
        climbed = mornings.select { |_, _, _, rise| rise >= RISE_MGDL }
                          .sort_by { |day, _, _, rise| [ -rise, -day.jd ] }
        rows = climbed.map { |day, early, later, rise| row_for(day, early, later, rise) }
        sources(:dawn_climb, rows, counter: counterweight(mornings.length - climbed.length))
      end

      private

      NEAR = 30

      def measured_mornings
        context.readings_by_day.filter_map do |day, readings|
          early = nearest(readings, EARLY_MINUTE)
          later = nearest(readings, LATER_MINUTE)
          next if early.nil? || later.nil?
          [ day, early, later, later[:value] - early[:value] ]
        end
      end

      def nearest(readings, minute)
        readings.select { (it[:minute] - minute).abs <= NEAR }
                .min_by { |r| [ (r[:minute] - minute).abs, r[:minute] ] }
      end

      def row_for(day, early, later, rise)
        source_row(day, note: note(:dawn, a: fmt(early[:value]), b: fmt(later[:value])),
                   meta: meta(:up_by, d: fmt(rise), unit: unit), focus: later)
      end
    end
  end
end
