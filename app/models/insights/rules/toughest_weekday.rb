module Insights
  module Rules
    # 4. One weekday clearly harder than the rest.
    #
    # The rewrite (SPEC §9): "Mondays are your toughest day" is a grade, and the
    # two numbers that justified it were in the body where they read as a
    # footnote. The title carries them, and the body says what actually went
    # wrong on those days — a low, or an evening above range — because a
    # weekday nobody can name a shape for is a weekday nobody can change.
    class ToughestWeekday < Base
      LEVER_INSTANCES = 3
      EVENING = (17 * 60)...(24 * 60)

      def call
        return nil if context.window.length < Thresholds::WEEKDAY_PERIOD_DAYS

        eligible = context.weekday_stats.select { it[:days] >= Thresholds::WEEKDAY_MIN_DAYS }
        worst = eligible.reject { skip.include?(it[:name].downcase) }.min_by { it[:tir] }
        return nil if worst.nil?

        others = eligible - [ worst ]
        return nil if others.empty?

        other_average = others.sum { it[:tir] } / others.length
        gap = other_average - worst[:tir]
        return nil if gap < Thresholds::WEEKDAY_GAP

        @worst = worst
        @other_average = other_average
        return nil unless mostly_harder?

        candidate(
          rank: 40 + gap.round,
          dot: :note,
          subject: worst[:name].downcase,
          title: say(:title, weekday: worst[:name], x: pct(worst[:tir]), y: pct(other_average)),
          body: -> { body },
          ask: say(:ask, weekday: worst[:name], x: pct(worst[:tir]), y: pct(other_average))
        )
      end

      # Every instance of that weekday, newest first: the claim is about a day
      # of the week, so the evidence is all of them, not the bad ones.
      def evidence
        return nil if @worst.nil?
        rows = instances.reverse.map { row_for(it) }
        sources(:toughest_weekday, rows, weekday: @worst[:name], counter: counterweight_line)
      end

      private

      # A few terrible Mondays pull the average of thirteen down on their own.
      # The claim is about Mondays, so most of them have to have been harder.
      def mostly_harder?
        harder = instances.count { it.tir < @other_average }
        harder.to_f / instances.length >= Thresholds::WEEKDAY_SHARE
      end

      def instances
        @instances ||=
          context.day_stats.select { (it.day.wday + 6) % 7 == @worst[:index] && it.any_readings? }
      end

      # ---- the lever --------------------------------------------------------

      # Two shapes a hard day takes, and whichever happened more often is the
      # one worth naming. A day can be both; it counts on both sides, and only
      # the winner is said.
      def with_lows
        @with_lows ||= instances.select { |stat| day_lows(stat.day).any? }
      end

      def with_evening_highs
        @with_evening_highs ||= instances.select do |stat|
          evening = (context.readings_by_day[stat.day] || []).select { EVENING.cover?(it[:minute]) }
          evening.any? &&
            evening.count { it[:value] > context.high }.to_f / evening.length >=
              Thresholds::HIGH_WINDOW_SHARE
        end
      end

      def day_lows(day)
        (context.readings_by_day[day] || []).select { it[:value] < context.low }
      end

      def winner
        @winner ||= with_lows.length >= with_evening_highs.length ?
          [ :body_lows, with_lows ] : [ :body_highs, with_evening_highs ]
      end

      def gate_met?
        return false if instances.length < LEVER_INSTANCES
        winner.last.length.to_f / instances.length >= 0.5
      end

      def body
        return counterweight_line unless gate_met?

        key, days = winner
        words = { k: Words.cap(Words.number(days.length)), n: Words.number(instances.length),
                  weekday: @worst[:name] }
        words[:h] = Words.hour(median_low_hour(days)) if key == :body_lows
        say(key, **words)
      end

      # Where those days bottomed out, typically. One hour, not a range: the
      # point is when to look, not a claim about every one of them.
      def median_low_hour(days)
        hours = days.map { |stat| day_lows(stat.day).min_by { it[:value] }[:minute] / 60 }
        Stats.median(hours).round
      end

      def counterweight_line = counterweight(y: pct(@other_average))

      def row_for(stat)
        readings = context.readings_by_day[stat.day] || []
        source_row(stat.day, note: note(:in_range, pct: pct(stat.tir)), meta: day_shape(stat, readings))
      end

      def day_shape(stat, readings)
        return meta(:lows_recorded) if readings.any? { it[:value] < context.low }
        return meta(:mostly_above) if stat.pct_high_total >= 25
        meta(:no_lows_no_highs)
      end
    end
  end
end
