module Insights
  module Rules
    # 5. Better or worse than the period before.
    class PeriodOverPeriod < Base
      THRESHOLD = 5

      def call
        previous = context.previous_aggregate
        return nil if previous.nil? || !previous.any? || !context.aggregate.any?

        delta = context.aggregate.tir - previous.tir
        return nil if delta.abs < THRESHOLD

        better = delta.positive?

        candidate(
          rank: 30 + delta.abs.round,
          dot: better ? :good : :warn,
          title: better ? "Better than the period before." : "Worse than the period before.",
          body: "#{pct(previous.tir)}% → #{pct(context.aggregate.tir)}% in range.",
          ask: better ? nil : dropped_ask(previous)
        )
      end

      private

      def dropped_ask(previous)
        "My time in range dropped from #{pct(previous.tir)}% to " \
          "#{pct(context.aggregate.tir)}%. What should I look at first?"
      end
    end
  end
end
