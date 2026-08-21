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
    end
  end
end
