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

      # The six weakest days in the period, lowest first: whichever way the
      # comparison went, these are the days that decided it.
      def evidence
        weakest = context.day_stats.select(&:any_readings?)
                         .sort_by { [ it.tir, -it.day.jd ] }.first(6)
        rows = weakest.map { row_for(it) }
        strong = context.day_stats.count { it.any_readings? && it.tir >= Context::GOOD_TIR }
        sources(:period_over_period, rows, counter: counterweight(strong))
      end

      private

      def row_for(stat)
        readings = context.readings_by_day[stat.day] || []
        key = readings.any? { it[:value] < context.low } ? :lows_recorded : :time_above
        source_row(stat.day, note: note(:in_range, pct: pct(stat.tir)), meta: meta(key))
      end

      def dropped_ask(previous)
        "My time in range dropped from #{pct(previous.tir)}% to " \
          "#{pct(context.aggregate.tir)}%. What should I look at first?"
      end
    end
  end
end
