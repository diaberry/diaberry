module Insights
  module Rules
    # 5. More or less time in range than the period before.
    #
    # The rewrite (SPEC §9): the title said which way it went and the body said
    # the two numbers, which left the person holding a direction and no idea
    # where it came from. The numbers move into the title, and the body names
    # the part of the day that accounts for most of the move — read from
    # `day_stats.hourly` on both sides, never from the readings table
    # (SPEC §11.2).
    class PeriodOverPeriod < Base
      THRESHOLD = 5
      LEVER_PREVIOUS_DAYS = 7
      LEVER_SHARE = 0.5

      def call
        previous = context.previous_aggregate
        return nil if previous.nil? || !previous.any? || !context.aggregate.any?

        @delta = context.aggregate.tir - previous.tir
        return nil if @delta.abs < THRESHOLD

        better = @delta.positive?

        candidate(
          rank: 30 + @delta.abs.round,
          dot: better ? :good : :warn,
          title: say(:title, more_less: say(better ? :more : :less),
                             cmp: context.window.comparison_label,
                             prev: pct(previous.tir), cur: pct(context.aggregate.tir)),
          body: -> { body },
          ask: better ? nil : say(:ask, prev: pct(previous.tir), cur: pct(context.aggregate.tir))
        )
      end

      # The six weakest days in the period, lowest first: whichever way the
      # comparison went, these are the days that decided it.
      def evidence
        weakest = context.day_stats.select(&:any_readings?)
                         .sort_by { [ it.tir, -it.day.jd ] }.first(6)
        rows = weakest.map { row_for(it) }
        sources(:period_over_period, rows, counter: counterweight_line)
      end

      private

      # ---- the lever --------------------------------------------------------

      # Both periods, one part of the day at a time, out of `hourly`. Ratios of
      # pooled readings, not means of per-day percentages: a day the sensor was
      # off for should not weigh as much as a whole one.
      Part = Struct.new(:index, :count, :below, :above, keyword_init: true) do
        def tir = count.zero? ? nil : (count - below - above) * 100.0 / count
        def below_share = count.zero? ? nil : below * 100.0 / count
        def above_share = count.zero? ? nil : above * 100.0 / count
      end

      def pooled(rows, index)
        hours = Context::PART_HOURS[index]
        vectors = Array(rows).map { DayVector.new(it) }.select(&:present?)
        Part.new(index: index, count: vectors.sum { it.count(hours) },
                 below: vectors.sum { it.below(hours) }, above: vectors.sum { it.above(hours) })
      end

      def now_parts = @now_parts ||= (0...4).map { pooled(context.day_stats, it) }
      def prev_parts = @prev_parts ||= (0...4).map { pooled(context.previous_stats, it) }

      def previous_measured
        Array(context.previous_stats).count { DayVector.new(it).present? }
      end

      # How much of the whole move each part is carrying: its share of the
      # period's readings times how far it moved.
      def contributions
        total = now_parts.sum(&:count)
        return [] if total.zero?

        (0...4).filter_map do |index|
          here, before = now_parts[index], prev_parts[index]
          next if here.tir.nil? || before.tir.nil?
          [ index, here.count.to_f / total * (here.tir - before.tir) ]
        end
      end

      # The part that moved the way the period moved, furthest. A part that went
      # the other way is not what explains a drop.
      def winner
        @winner ||= contributions.select { |_, amount| amount * @delta > 0 }
                                 .max_by { |_, amount| amount.abs }
      end

      def gate_met?
        return false if previous_measured < LEVER_PREVIOUS_DAYS || winner.nil?
        winner.last.abs >= LEVER_SHARE * @delta.abs
      end

      def body
        return counterweight_line unless gate_met?

        index = winner.first
        here, before = now_parts[index], prev_parts[index]
        above = (here.above_share - before.above_share).abs
        below = (here.below_share - before.below_share).abs
        key, a, b = above >= below ? [ :body_above, here.above_share, before.above_share ] :
                                     [ :body_below, here.below_share, before.below_share ]
        say(key, plural: Words::PLURAL[index], a: pct(a), b: pct(b))
      end

      def counterweight_line
        counterweight(context.day_stats.count { it.any_readings? && it.tir >= Context::GOOD_TIR })
      end

      def row_for(stat)
        readings = context.readings_by_day[stat.day] || []
        key = readings.any? { it[:value] < context.low } ? :lows_recorded : :time_above
        source_row(stat.day, note: note(:in_range, pct: pct(stat.tir)), meta: meta(key))
      end
    end
  end
end
