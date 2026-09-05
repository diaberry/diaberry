module Insights
  module Rules
    # 12. A warning about the numbers themselves, so it floats above the rest.
    #
    # The rewrite (SPEC §9): the title said how much was missing and the body
    # explained why that matters, which is a thing a person can do nothing
    # about. It now says how much we could see, and the body says **where** the
    # gaps were — the one form of this warning somebody can act on, because a
    # sensor that drops out every night is a sensor slept on.
    class SensorGaps < Base
      THRESHOLD = 70.0
      DAY_COVERED = 70.0
      LEVER_SHARE = 0.5

      def call
        return nil unless context.aggregate.any?

        wear = context.aggregate.sensor_pct
        return nil if wear >= THRESHOLD

        candidate(
          rank: 50,
          dot: :warn,
          title: say(:title, wear: wear.round),
          body: -> { body }
        )
      end

      # The days with the least coverage first — the days the rest of the tab
      # is quietly built on.
      def evidence
        sources(:sensor_gaps, thin.map { row_for(it) }, counter: counterweight_line)
      end

      private

      # A day with a warm-up in it never reaches a hundred, so "fully covered"
      # has to mean nearly (SPEC §8.4.2).
      FULLY_COVERED = 95.0

      def thin
        @thin ||= context.day_stats.select { it.sensor_pct < THRESHOLD }
                         .sort_by { [ it.sensor_pct, -it.day.jd ] }
      end

      # ---- the lever --------------------------------------------------------

      # Readings the day should have held in those hours and did not, summed
      # over the period. Counted in readings rather than in days, because a
      # night missing four hours and a night missing ten are not the same gap.
      def missing_by_part
        @missing_by_part ||= (0...4).map do |index|
          hours = Context::PART_HOURS[index]
          context.day_stats.sum do |stat|
            vector = DayVector.new(stat)
            next 0.0 unless vector.present?
            per_hour = stat.expected_count / 24.0
            hours.sum { [ per_hour - vector.count(it..it), 0.0 ].max }
          end
        end
      end

      def winner
        @winner ||= begin
          total = missing_by_part.sum
          index = missing_by_part.each_with_index.max_by(&:first).last
          total.positive? && missing_by_part[index] / total >= LEVER_SHARE ? index : nil
        end
      end

      # The days that part was actually thin on, which is what the sentence
      # counts — not the days the whole of which was thin.
      def thin_in_part(index)
        hours = Context::PART_HOURS[index]
        context.day_stats.count do |stat|
          vector = DayVector.new(stat)
          vector.present? && vector.coverage(hours) < DAY_COVERED
        end
      end

      def body
        return counterweight_line if winner.nil?

        thin_days = thin_in_part(winner)
        say(:body, span: Words::SPAN[winner], k: Words.number(thin_days),
                   noun: (winner.zero? ? "night" : "day").pluralize(thin_days))
      end

      def counterweight_line
        counterweight(context.day_stats.count { it.sensor_pct >= FULLY_COVERED })
      end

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
