module Insights
  module Rules
    # 11. Days that swing hard, whatever their average says.
    class ChoppyDays < Base
      THRESHOLD = 3

      def call
        days = context.choppy_days.length
        return nil if days < THRESHOLD

        candidate(
          rank: 15 + days * 2,
          dot: :note,
          title: "Some days swing hard.",
          body: "#{days} days had high variability — worth a look at what those days shared.",
          ask: "#{days} of my days in the last #{period} swung a lot more than the others. " \
               "How do I find what they had in common?"
        )
      end

      # The days that swung, widest first, each with the range it covered.
      def evidence
        choppy = context.choppy_days.sort_by { [ -it.cv, -it.day.jd ] }
        rows = choppy.map { row_for(it) }
        steady = context.day_stats.count(&:any_readings?) - choppy.length
        sources(:choppy_days, rows, counter: counterweight(steady))
      end

      private

      def row_for(stat)
        source_row(stat.day, note: note(:variability, cv: pct(stat.cv)),
                   meta: meta(:spread, min: fmt(stat.min_mgdl), max: fmt(stat.max_mgdl), unit: unit))
      end
    end
  end
end
