module Insights
  module Rules
    # 3. Nothing below range at all — worth saying out loud.
    class NoLows < Base
      def call
        return nil unless context.aggregate.any?
        return nil if context.lows.any?

        candidate(
          rank: 5,
          dot: :good,
          group: :lows,
          title: say(:title),
          body: say(:body, low: fmt(context.low), unit: unit)
        )
      end
    end
  end
end
