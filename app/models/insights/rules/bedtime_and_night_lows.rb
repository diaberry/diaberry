module Insights
  module Rules
    # 22. Where you were at bedtime, and what the night did.
    #
    # The one number about a night a person can still change that evening, and
    # it needs nothing logged: two glucose readings and a low between them. The
    # line is the person's own middle evening, not the one that separates the
    # nights best, because a line that is searched for always finds something.
    class BedtimeAndNightLows < Base
      T = Thresholds

      def self.lane = :lows

      MMOL_STEP = 0.5
      MGDL_STEP = 10.0
      NIGHT = (0...6)

      Evening = Struct.new(:day, :reading, :low, keyword_init: true) do
        def value = reading[:value]
      end

      def call
        return nil if lower.length < T::BEDTIME_NIGHTS || higher.length < T::BEDTIME_NIGHTS
        return nil if hits.length < T::BEDTIME_LOWS
        return nil if share(lower) < share(higher) * T::BEDTIME_TIMES
        return nil if share(lower) - share(higher) < T::BEDTIME_GAP

        candidate(
          rank: 35 + hits.length * 3,
          dot: :low,
          window: "nights",
          explains: explains_lows?(hits.map(&:low)),
          title: say(:title, **words),
          body: -> { say(:body, **words) },
          ask: say(:ask, **words)
        )
      end

      # Every evening under the line, the ones that went low first and newest
      # first within each, so the list opens on what the claim is about.
      def evidence
        return nil if evenings.empty?
        rows = (hits.reverse + (lower - hits).reverse).map { row_for(it) }
        sources(:bedtime_and_night_lows, rows, counter: counterweight_line, line: fmt(line),
                unit: unit, t: bedtime)
      end

      private

      def words
        { line: fmt(line), unit: unit, t: bedtime,
          k: Words.number(hits.length), n: Words.number(lower.length) }
      end

      # Nobody tells Diaberry when they went to bed, so the sentence says the
      # hour and not the word.
      def bedtime = Words.hour(T::BEDTIME_MINUTE / 60)

      # An evening that was already low is left out: that low needs no
      # forecast. So is a night the sensor did not see, or one whose morning is
      # outside the period.
      def evenings
        @evenings ||= context.dates.filter_map do |day|
          next unless night_seen?(day + 1)
          reading = bedtime_reading(day)
          next if reading.nil? || reading[:value] < context.low
          Evening.new(day: day, reading: reading, low: low_after(day, reading))
        end
      end

      def night_seen?(morning)
        context.readings_by_day.key?(morning) &&
          DayVector.new(context.stats_by_day[morning]).coverage(NIGHT) >= T::BEDTIME_COVERAGE
      end

      def bedtime_reading(day)
        (context.readings_by_day[day] || [])
          .select { (it[:minute] - T::BEDTIME_MINUTE).abs <= T::BEDTIME_NEAR }
          .min_by { [ (it[:minute] - T::BEDTIME_MINUTE).abs, it[:minute] ] }
      end

      def low_after(day, reading)
        context.lasting_lows.find do |low|
          low.start_at > reading[:at] &&
            (low.day == day || (low.day == day + 1 && low.part.zero?))
        end
      end

      # The middle evening, to a number a person would say.
      def line
        @line ||= begin
          middle = Stats.median(evenings.map(&:value))
          step = Glucose::Units.mgdl?(context.units) ? MGDL_STEP : MMOL_STEP * Glucose::Units::MGDL_PER_MMOL
          (middle / step).round * step
        end
      end

      def lower = @lower ||= evenings.empty? ? [] : evenings.select { it.value < line }
      def higher = @higher ||= evenings - lower
      def hits = @hits ||= lower.select(&:low)

      def share(nights) = nights.count(&:low).to_f / nights.length

      # The evenings it is compared with are under the rows and not in the
      # sentence: two pairs of numbers in one line read as a puzzle.
      def counterweight_line
        lows = higher.count(&:low)
        return say(:counter_never, n: Words.number(higher.length)) if lows.zero?
        counterweight(k: Words.number(lows), n: Words.number(higher.length))
      end

      def row_for(evening)
        said = { v: fmt(evening.value), t: Words.clock(evening.reading[:minute]) }
        return source_row(evening.day, note: note(:bedtime_clear, **said), focus: evening.reading) if evening.low.nil?

        source_row(evening.day, note: note(:bedtime_low, **said, t2: Words.clock(evening.low.minute)),
                   meta: meta(:down_to, v: fmt(evening.low.value), unit: unit), focus: evening.reading)
      end
    end
  end
end
