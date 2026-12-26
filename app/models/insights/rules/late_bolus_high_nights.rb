module Insights
  module Rules
    # 24. High nights after a big bolus late in the evening.
    #
    # Nobody logs "a late dinner", but the bolus for it is there. It has to be
    # one the person gave: a loop gives boluses all evening, a small one is a
    # correction, and one taken while already high is an answer to the high and
    # not what came before it. So a big bolus is over 3 U, the size up to which
    # an unmarked one is filed as the loop's own (`Nightscout::Mapper`).
    #
    # The nights that stayed in range are asked the same question, and nothing
    # is said unless the answer is clearly different. The sentence leaves that
    # out: two shares side by side read as a puzzle.
    class LateBolusHighNights < Base
      T = Thresholds

      def self.lane = :highs

      NIGHT = (0...6)

      Night = Struct.new(:evening, :above, :bolus, keyword_init: true) do
        def high? = above >= Thresholds::HIGH_WINDOW_SHARE
        def late? = !bolus.nil?
      end

      def call
        return nil if too_many_to_tell?
        return nil if high.length < T::LATE_BOLUS_HIGH_NIGHTS || fine.length < T::LATE_BOLUS_FINE_NIGHTS
        return nil if hits.length < T::LATE_BOLUS_HITS || share(high) < T::LATE_BOLUS_SHARE
        return nil if share(high) < share(fine) * T::LATE_BOLUS_TIMES
        return nil if share(high) - share(fine) < T::LATE_BOLUS_GAP

        candidate(
          rank: 45 + hits.length * 3,
          dot: :high,
          window: "nights",
          explains: true,
          title: say(:title, **words),
          body: nil,
          ask: say(:ask, **words)
        )
      end

      # Every high night, the ones after a late bolus first and newest first
      # within each, filed under the evening the row is about.
      def evidence
        rows = (hits.reverse + (high - hits).reverse).map { row_for(it) }
        sources(:late_bolus_high_nights, rows, counter: counterweight(fine.length), high: fmt(context.high), unit: unit)
      end

      private

      def words
        { k: Words.number(hits.length), n: Words.number(high.length), u: Words.units(T::LATE_BOLUS_UNITS), t: late_from }
      end

      def late_from = Words.hour(T::LATE_BOLUS_MINUTE / 60)

      # Only nights whose evening is in the period too, and that the sensor saw.
      def nights
        @nights ||= context.dates.filter_map do |evening|
          stat = context.stats_by_day[evening + 1]
          next if stat.nil? || !context.stats_by_day.key?(evening)
          vector = DayVector.new(stat)
          next if vector.coverage(NIGHT) < T::LATE_BOLUS_COVERAGE
          Night.new(evening: evening, above: vector.above(NIGHT).to_f / vector.count(NIGHT), bolus: late_bolus(evening))
        end
      end

      def high = @high ||= nights.select(&:high?)
      def fine = @fine ||= nights - high
      def hits = @hits ||= high.select(&:late?)

      def share(some) = some.count(&:late?).to_f / some.length

      def big_by_day
        @big_by_day ||= context.hand_boluses.select { it[:units] > T::LATE_BOLUS_UNITS }.group_by { it[:day] }
      end

      # A fully closed loop that says nothing about whose boluses are whose can
      # give big ones all day. Nobody eats that often, so nobody is named.
      def too_many_to_tell? = big_by_day.values.sum(&:length) > days_with_data * T::LATE_BOLUS_A_DAY

      def late_bolus(evening)
        late_ones(evening).reverse.find { |bolus| glucose_at(bolus)&.then { it <= context.high } }
      end

      def late_ones(evening) = (big_by_day[evening] || []).select { it[:minute] >= T::LATE_BOLUS_MINUTE }

      # Nil when the sensor was quiet: no answer, and then it is not counted.
      def glucose_at(bolus)
        context.readings_touching(bolus[:at] - T::LATE_BOLUS_READING_MIN.minutes, bolus[:at]).last&.dig(:value)
      end

      def row_for(night)
        source_row(night.evening, note: said_of(night), meta: meta(:night_above, pct: pct(night.above * 100)),
                                  focus: night.bolus&.then { { minute: it[:minute], value: glucose_at(it) } })
      end

      # A bolus that was there and not counted says why, so no row denies one the
      # person remembers giving.
      def said_of(night)
        bolus = night.bolus || late_ones(night.evening).last
        return note(:no_late_bolus, t: late_from) if bolus.nil?

        key = if night.late? then :late_bolus
        elsif glucose_at(bolus) then :late_bolus_high
        else :late_bolus_unseen
        end
        note(key, u: Words.units(bolus[:units]), t: Words.clock(bolus[:minute]))
      end
    end
  end
end
