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
          title: "Your mornings start with a climb.",
          body: "Typically #{fmt(early.median)} at 4 am, #{fmt(later.median)} by 8 am.",
          ask: "My glucose climbs from #{fmt(early.median)} to #{fmt(later.median)} between " \
               "4 and 8 am. Is this dawn phenomenon, and should we adjust my basal?"
        )
      end
    end
  end
end
