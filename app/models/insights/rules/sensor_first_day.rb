module Insights
  module Rules
    # 21. What a new sensor reads before it has settled.
    #
    # Most people believe their sensors run low on the first day and have no
    # way to check it, because checking it means comparing twelve hours of a
    # new sensor against the same twelve hours of the days before — which is
    # what `day_stats.hourly` is for. Needs the kit kinds (SPEC §5.6).
    class SensorFirstDay < Base
      STARTS = 6
      WARMUP = 12.hours
      MIN_READINGS = 36
      LOOKBACK = 3
      GAP_MGDL = 18.0
      AGREEMENT = 0.7

      def call
        return nil if diffs.length < STARTS
        return nil if median_diff.abs < GAP_MGDL
        return nil if agreeing.length.to_f / diffs.length < AGREEMENT

        candidate(
          rank: 40 + agreeing.length * 2,
          dot: :warn,
          title: say(:title, low_high: say(low? ? :low : :high),
                             k: Words.number(agreeing.length), n: Words.number(diffs.length)),
          body: -> { counterweight_line },
          ask: say(:ask, d: fmt(median_diff.abs), unit: unit,
                         lower_higher: say(low? ? :lower : :higher))
        )
      end

      # Every start we could measure, newest first, with what it read against
      # what the days before it read at the same hours.
      def evidence
        return nil if diffs.empty?
        sources(:sensor_first_day, diffs.reverse.map { row_for(it) }, counter: counterweight_line)
      end

      private

      def starts
        @starts ||= context.kit_events.select { it[:kind] == "sensor_start" }.sort_by { it[:at] }
      end

      # One row per start we could measure both ends of: half a day of readings
      # on the new sensor, and three whole days behind it to compare against.
      def diffs
        @diffs ||= starts.filter_map do |start|
          fresh = readings_after(start[:at])
          next if fresh.length < MIN_READINGS
          before = usual_at(start)
          next if before.nil?

          now = Stats.mean(fresh.map { it[:value] })
          { start: start, first: now, usual: before, diff: now - before }
        end
      end

      def readings_after(at)
        context.readings_touching(at, at + WARMUP).select { it[:at] >= at && it[:at] < at + WARMUP }
      end

      # The same twelve hours of the clock on the three days before, pooled by
      # how many readings each held. All three must carry `hourly`, or there is
      # nothing honest to compare against.
      def usual_at(start)
        hours = warmup_hours(start[:minute] / 60)
        rows = (1..LOOKBACK).map { context.stats_by_day[start[:day] - it] }
        vectors = rows.map { DayVector.new(it) }
        return nil unless vectors.all?(&:present?)

        counts = vectors.sum { it.count(hours) }
        return nil if counts.zero?
        vectors.sum { (it.mean(hours) || 0.0) * it.count(hours) } / counts
      end

      # Twelve hours from the one it started in, round the clock.
      def warmup_hours(hour) = (hour...(hour + 12)).map { it % 24 }

      def median_diff = @median_diff ||= Stats.median(diffs.map { it[:diff] })

      def low? = median_diff.negative?

      def agreeing
        @agreeing ||= diffs.select { it[:diff].negative? == low? && !it[:diff].zero? }
      end

      # The size of it, and how many sensors did not do it (SPEC §9 rule 21).
      def counterweight_line
        counterweight(diffs.length - agreeing.length, d: fmt(median_diff.abs), unit: unit,
                      under_over: say(low? ? :under : :over), low_high: say(low? ? :low : :high))
      end

      def row_for(row)
        source_row(row[:start][:day],
                   note: note(:sensor_start, t: Words.clock(row[:start][:minute]),
                              v: fmt(row[:first]), v0: fmt(row[:usual])),
                   meta: meta(:against_before, d: fmt(row[:diff].abs), unit: unit,
                              under_over: say(row[:diff].negative? ? :under : :over)))
      end
    end
  end
end
