module Insights
  module Rules
    # 23. Highs that will not come down.
    #
    # A high after food is a day with type 1 in it. One that is still there four
    # hours later, with a loop giving insulin all along, is another thing, and
    # it needs nothing logged to see. The row says how often and stops: how old
    # the site was explained these over the synthetic year no better than chance.
    class LongHighs < Base
      T = Thresholds

      def self.lane = :highs

      Stretch = Struct.new(:day, :from, :to, :peak, keyword_init: true) do
        def minutes = ((to[:at] - from[:at]) / 60).round
      end

      def call
        return nil if stretches.length < T::LONG_HIGH_TIMES

        candidate(
          rank: 35 + stretches.length * 3,
          dot: :high,
          title: say(:title, k: Words.cap(Words.number(stretches.length)),
                             period: Words.period_phrase(context.window), **words),
          body: nil,
          ask: say(:ask, k: Words.number(stretches.length), period_word: period, unit: unit, **words)
        )
      end

      # Every one of them, newest first, with the dot on its highest reading.
      def evidence
        sources(:long_highs, stretches.reverse.map { row_for(it) }, counter: counterweight_line)
      end

      private

      def words = { high: fmt(line), hours: Words.number(T::LONG_HIGH_HOURS) }

      # Never under the person's own high limit: somebody whose range runs to
      # 11 was in range at 10.5.
      def line = [ T::LONG_HIGH_MGDL, context.high ].max

      # One pass over the period. Any reading at the line or under it ends a
      # stretch, and so does a sensor that went quiet, because the sentence says
      # "stayed". Midnight does not: the stretch belongs to the day it began.
      def stretches
        @stretches ||= begin
          runs = context.readings.slice_when { |a, b| (a[:value] > line) != (b[:value] > line) || quiet?(a, b) }
          runs.filter_map { stretch_of(it) }.select { it.minutes > T::LONG_HIGH_HOURS * 60 }
        end
      end

      def quiet?(a, b) = b[:at] - a[:at] > T::EPISODE_GAP_MIN * 60

      def stretch_of(run)
        return if run.first[:value] <= line
        Stretch.new(day: run.first[:day], from: run.first, to: run.last, peak: run.max_by { it[:value] })
      end

      def counterweight_line = counterweight(days_with_data - stretches.map(&:day).uniq.length)

      # The day's own trace is what the row draws, so the dot is on it only when
      # the peak came before midnight.
      def row_for(stretch)
        source_row(stretch.day,
                   note: note(:long_high, t1: Words.clock(stretch.from[:minute]), t2: Words.clock(stretch.to[:minute])),
                   meta: meta(:long_high, dur: Words.duration(stretch.minutes), v: fmt(stretch.peak[:value]), unit: unit),
                   focus: (stretch.peak if stretch.peak[:day] == stretch.day))
      end
    end
  end
end
