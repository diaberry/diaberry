module Insights
  module Rules
    # 10. A run of good days. No question attached — this one is just good news.
    class BestStretch < Base
      MIN_DAYS = 4

      def call
        run = longest_run
        return nil if run.nil? || run.length < MIN_DAYS

        candidate(
          rank: 10 + run.length,
          dot: :good,
          title: say(:title, n: run.length),
          body: say(:body, from: short_date(run.first), to: short_date(run.last))
        )
      end

      # The run itself, in order. Good news gets its receipts too.
      def evidence
        run = longest_run
        return nil if run.nil? || run.length < MIN_DAYS
        sources(:best_stretch, run.map { row_for(it) })
      end

      private

      def row_for(day)
        source_row(day, note: note(:in_range, pct: pct(day_tir(day) || 0)))
      end

      # In a row is by the calendar: `dates` leaves out the days a tag filter
      # hides, and a run does not reach across one.
      def longest_run
        context.dates.select { good?(context.stats_by_day[it]) }
               .slice_when { |day, following| following != day + 1 }
               .max_by(&:length)
      end

      def good?(stat) = stat&.any_readings? && stat.tir >= Context::GOOD_TIR

      def short_date(date) = "#{date.day} #{Window::MONTHS[date.month - 1]}"
    end
  end
end
