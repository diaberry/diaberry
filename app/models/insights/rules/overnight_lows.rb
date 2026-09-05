module Insights
  module Rules
    # 13. Lows that happen while asleep — the ones worth catching.
    #
    # The rewrite (SPEC §9): readings still decide whether the pattern is
    # there, but the title counts the **episodes** the rows below it show, so
    # the sentence and its receipts are counting the same thing. The body says
    # what the loop had already done about it: a basal cut to zero for over an
    # hour that did not stop the low is not something the person can dose their
    # way out of.
    class OvernightLows < Base
      SHARE = 60.0
      UNTIL_MINUTE = 6 * 60

      def call
        lows = context.lows
        return nil if lows.empty?

        overnight = lows.count { it[:minute] < UNTIL_MINUTE }
        return nil if overnight * 100.0 / lows.length < SHARE
        # A dip that begins before six and bottoms out after it is overnight
        # readings and a morning low. The trigger sees the readings, the rows
        # see the episode, and with no row there is nothing to say.
        return nil if nights.zero?

        candidate(
          rank: 45,
          dot: :low,
          group: :lows,
          window: Words::EXPWIN[0],
          title: title,
          body: body,
          ask: say(:ask, share: share)
        )
      end

      # One row per overnight episode, newest first — an episode, not a
      # reading, so a long dip is one night rather than twelve rows.
      def evidence
        rows = overnight_episodes.reverse.map { row_for(it) }
        sources(:overnight_lows, rows, counter: counterweight_line)
      end

      private

      def overnight_episodes
        @overnight_episodes ||= context.low_episodes.select { it.part.zero? }
      end

      def nights = overnight_episodes.length
      def all_lows = context.low_episodes.length

      # The share the clinic question quotes is the share the title says, so
      # the two cannot disagree in front of a nurse.
      def share = (nights * 100.0 / all_lows).round

      def title
        return say(:title_fallback, period: Words.period_phrase(context.window)) if all_lows == 1

        say(:title, k: Words.cap(Words.number(nights)), n: Words.number(all_lows),
                    count: nights)
      end

      # ---- the lever --------------------------------------------------------

      # The nights the loop had already taken the basal to zero for most of the
      # two hours in front of the low, and it happened anyway.
      def cut
        @cut ||= overnight_episodes.select do |episode|
          zero_temp_minutes_before(episode) >= Thresholds::ZERO_TEMP_MINUTES
        end
      end

      def gate_met? = nights >= 3 && cut.any?

      def body
        return counterweight_line unless gate_met?
        say(:body, j: Words.number(cut.length))
      end

      # Minutes of zero basal inside the window, summed over every temp basal
      # that reaches into it: two half-hour suspends in a row are an hour.
      def zero_temp_minutes_before(episode)
        to = episode.nadir[:at]
        from = to - Thresholds::ZERO_TEMP_WINDOW
        context.temp_basals.sum { overlap_minutes(it, from, to) }
      end

      # A temp basal with no duration has no measurable stretch to count, so it
      # counts for nothing rather than for everything.
      def overlap_minutes(temp, from, to)
        return 0.0 unless temp[:rate]&.zero?

        started = temp[:at]
        ended = started + temp[:duration_min].to_i.minutes
        [ [ ended, to ].min - [ started, from ].max, 0 ].max / 60.0
      end

      def counterweight_line
        counterweight(days_with_data - overnight_episodes.map(&:day).uniq.length, **low_words)
      end

      def row_for(episode)
        source_row(episode.day, note: note(:low_at, t: Words.clock(episode.minute)),
                   meta: meta(:down_to, v: fmt(episode.value), unit: unit),
                   focus: episode.nadir)
      end
    end
  end
end
