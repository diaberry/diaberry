module Insights
  module Rules
    # 11. Days that swing hard, whatever their average says.
    class ChoppyDays < Base
      THRESHOLD = 3

      def call
        days = context.choppy_days.length
        return nil if days < THRESHOLD

        candidate(
          rank: 15 + days * 2,
          dot: :note,
          title: "Some days swing hard.",
          body: "#{days} days had high variability — worth a look at what those days shared.",
          ask: "#{days} of my days in the last #{period} swung a lot more than the others. " \
               "How do I find what they had in common?"
        )
      end
    end
  end
end
