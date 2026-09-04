module Insights
  module Rules
    # 12. A warning about the numbers themselves, so it floats above the rest.
    class SensorGaps < Base
      THRESHOLD = 70.0

      def call
        return nil unless context.aggregate.any?

        wear = context.aggregate.sensor_pct
        return nil if wear >= THRESHOLD

        candidate(
          rank: 50,
          dot: :warn,
          title: "Your sensor was off #{(100 - wear).round}% of the time.",
          body: "Below 70% wear these numbers get unreliable."
        )
      end

      # The days with the least coverage first — the days the rest of the tab
      # is quietly built on.
      def evidence
        thin = context.day_stats.select { it.sensor_pct < THRESHOLD }
                      .sort_by { [ it.sensor_pct, -it.day.jd ] }
        covered = context.day_stats.count { it.sensor_pct >= FULLY_COVERED }
        sources(:sensor_gaps, thin.map { row_for(it) }, counter: counterweight(covered))
      end

      private

      # A day with a warm-up in it never reaches a hundred, so "fully covered"
      # has to mean nearly (SPEC §8.4.2).
      FULLY_COVERED = 95.0

      def row_for(stat)
        source_row(stat.day, note: note(:sensor_off, h: hours(stat.gap_minutes)),
                   meta: meta(:covered, pct: pct(stat.sensor_pct)))
      end

      def hours(minutes)
        value = (minutes / 60.0).round(1)
        value == value.to_i ? value.to_i.to_s : value.to_s
      end
    end
  end
end
