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
          title: "Your best stretch: #{run.length} days in a row.",
          body: "From #{short_date(run.first)} to #{short_date(run.last)}, all above 70%."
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

      def longest_run
        best = nil
        current = []

        context.dates.each do |date|
          stat = context.stats_by_day[date]
          if stat&.any_readings? && stat.tir >= Context::GOOD_TIR
            current << date
          else
            best = current.dup if best.nil? || current.length > best.length
            current = []
          end
        end
        best = current.dup if best.nil? || current.length > best.length
        best.presence
      end

      def short_date(date) = "#{date.day} #{Window::MONTHS[date.month - 1]}"
    end
  end
end
