module Insights
  module Rules
    # 11. Days that swing hard, whatever their average says.
    #
    # The rewrite (SPEC §9): "Some days swing hard" named nothing, and the body
    # then said the count and told the person to go and find the pattern
    # themselves. The title carries the count and what swinging means; the body
    # does the looking, and the first place to look is what those days were fed.
    class ChoppyDays < Base
      THRESHOLD = 3
      LEVER_DAYS = 3
      GRAM_STEP = 10
      BIG_CARBS_QUANTILE = 0.75

      def call
        return nil if choppy.length < THRESHOLD

        candidate(
          rank: 15 + choppy.length * 2,
          dot: :note,
          title: say(:title, n: Words.cap(Words.number(choppy.length))),
          body: -> { body },
          ask: say(:ask, n: Words.cap(Words.number(choppy.length)), period: period)
        )
      end

      # The days that swung, widest first, each with the range it covered.
      def evidence
        sources(:choppy_days, choppy.map { row_for(it) }, counter: counterweight_line)
      end

      private

      def choppy
        @choppy ||= context.choppy_days.sort_by { [ -it.cv, -it.day.jd ] }
      end

      def steady
        @steady ||= context.day_stats.select(&:any_readings?) - choppy
      end

      # ---- the lever --------------------------------------------------------

      # A big day's worth of carbs for this person, not a number from a book:
      # the top quarter of the days they logged anything on, to the nearest ten.
      def big_carbs
        @big_carbs ||= begin
          logged = context.day_stats.map { it.carbs_g.to_f }.select(&:positive?).sort
          logged.empty? ? nil :
            (Glucose::Stats.quantile(logged, BIG_CARBS_QUANTILE) / GRAM_STEP).round * GRAM_STEP
        end
      end

      def big_choppy = @big_choppy ||= choppy.select { big_carbs && it.carbs_g >= big_carbs }

      def gate_met?
        return false if big_carbs.nil? || big_carbs.zero?
        return false if steady.count { it.carbs_g.to_f.positive? } < LEVER_DAYS
        big_choppy.length.to_f / choppy.length >= 0.5
      end

      def body
        return counterweight_line unless gate_met?
        say(:body, k: Words.cap(Words.number(big_choppy.length)), g: big_carbs)
      end

      def counterweight_line = counterweight(steady.length)

      def row_for(stat)
        source_row(stat.day, note: note(:variability, cv: pct(stat.cv)),
                   meta: meta(:spread, min: fmt(stat.min_mgdl), max: fmt(stat.max_mgdl), unit: unit))
      end
    end
  end
end
