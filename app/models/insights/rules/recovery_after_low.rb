module Insights
  module Rules
    # 14. What happens after a low, rather than what led to it.
    #
    # A person knows they went low. What they cannot see from the diary is the
    # shape of the hour after it: how long it took to come back, and how often
    # coming back turned into going too far. Shares `:rebound` with
    # `ReboundHighs` (SPEC §9), which says the same thing from the other end.
    class RecoveryAfterLow < Base
      THRESHOLD = 5
      AFTER = 2.hours
      TREATMENT_WINDOW = 30.minutes
      LEVER_TREATED = 3
      MINUTE_STEP = 5
      GRAM_STEP = 5

      def call
        return nil if recovered.length < THRESHOLD
        # With nothing above range afterwards there is no second clause to say,
        # and the first alone is good news wearing a warning's colours.
        return nil if overshot.empty?

        candidate(
          rank: 30 + overshot.length * 3,
          dot: :low,
          group: :rebound,
          title: say(:title, med: median_recovery, k: Words.number(overshot.length),
                             n: Words.number(recovered.length)),
          body: -> { body },
          ask: say(:ask, med: median_recovery, k: Words.number(overshot.length),
                         n: Words.number(recovered.length))
        )
      end

      # Every low that came back, newest first, each showing how long it took.
      def evidence
        sources(:recovery_after_low, recovered.reverse.map { row_for(it) },
                counter: counterweight_line)
      end

      private

      def recovered = @recovered ||= context.low_episodes.select(&:recovery_at)

      # Back in range, and then past it: the two hours after the recovery, not
      # after the low, because the question is about the treatment.
      def overshot
        @overshot ||= recovered.select do |episode|
          from = episode.recovery_at
          context.readings_touching(from, from + AFTER).any? do |reading|
            reading[:at] > from && reading[:at] <= from + AFTER && reading[:value] > context.high
          end
        end
      end

      def median_recovery
        @median_recovery ||= begin
          minutes = recovered.map { ((it.recovery_at - it.nadir[:at]) / 60).round }
          (Stats.median(minutes) / MINUTE_STEP).round * MINUTE_STEP
        end
      end

      # ---- the lever --------------------------------------------------------

      # What went in to treat the ones that overshot: the grams logged in the
      # half hour from the moment each bottomed out.
      def treatment_grams
        @treatment_grams ||= overshot.filter_map do |episode|
          from = episode.nadir[:at]
          grams = context.carb_entries
                         .select { it[:at] >= from && it[:at] <= from + TREATMENT_WINDOW }
                         .sum { it[:carbs].to_f }
          grams.positive? ? grams : nil
        end
      end

      def body
        return counterweight_line if treatment_grams.length < LEVER_TREATED

        say(:body, g: (Stats.median(treatment_grams) / GRAM_STEP).round * GRAM_STEP)
      end

      def counterweight_line = counterweight(recovered.length - overshot.length)

      def row_for(episode)
        source_row(episode.day,
                   note: note(:recovery, t: Words.clock(episode.minute),
                              t2: Words.clock(minute_of(episode.recovery_at))),
                   meta: meta(:gap, gap: Words.gap(((episode.recovery_at - episode.nadir[:at]) / 60).round)),
                   focus: episode.nadir)
      end

      def minute_of(at)
        local = at.in_time_zone(context.timezone)
        local.hour * 60 + local.min
      end
    end
  end
end
