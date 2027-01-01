module Insights
  module Rules
    # 7. A low, then a high right after it.
    #
    # The rewrite (SPEC §9): the title counts episodes, which is what the rows
    # below it are — the old body counted the same lows the sources counted and
    # said a different number. The body compares how much sugar went into the
    # lows that came back too far against the ones that did not, which is the
    # only lever anyone has over a rebound.
    #
    # It also says how long coming back took. That was a rule of its own,
    # Recovery after a low, telling the same story from the lows' end with a
    # count of its own.
    class ReboundHighs < Base
      def self.lane = :highs

      THRESHOLD = 3
      LEVER_TREATED = 4     # episodes with grams logged, before the sides matter
      LEVER_PER_SIDE = 2
      GRAM_STEP = 5
      TREATMENT_WINDOW = 30.minutes
      MINUTE_STEP = 5

      def call
        return nil if rebounded.length < THRESHOLD
        return nil unless fair_share?(rebounded.length, episodes.length)

        candidate(
          rank: 35 + rebounded.length * 3,
          dot: :high,
          title: say(:title, k: Words.cap(Words.number(rebounded.length)),
                             n: Words.number(episodes.length)),
          body: -> { body },
          ask: say(:ask, k: Words.cap(Words.number(rebounded.length)), period: period)
        )
      end

      # Every low that turned into a high, newest first, with the dot on the
      # high rather than the low: the high is the part the claim is about.
      def evidence
        sources(:rebound_highs, rebounded.reverse.map { row_for(it) },
                counter: counterweight_line)
      end

      private

      def episodes = @episodes ||= context.lasting_lows
      def rebounded = @rebounded ||= episodes.select(&:rebounded)
      def stayed_down = @stayed_down ||= episodes.reject(&:rebounded)

      # ---- the lever --------------------------------------------------------

      # What went in to treat the low: the grams logged in the half hour from
      # the moment it bottomed out.
      def treatment_grams(episode)
        from = episode.nadir[:at]
        context.carb_entries.select { it[:at] >= from && it[:at] <= from + TREATMENT_WINDOW }
               .sum { it[:carbs].to_f }
      end

      def treated(list) = list.map { treatment_grams(it) }.select(&:positive?)

      def treated_up = @treated_up ||= treated(rebounded)
      def treated_down = @treated_down ||= treated(stayed_down)

      def gate_met?
        treated_up.length + treated_down.length >= LEVER_TREATED &&
          treated_up.length >= LEVER_PER_SIDE && treated_down.length >= LEVER_PER_SIDE
      end

      # Logged first — what went in to treat the low — then what the loop still
      # had working when the high came (SPEC §9). How long coming back took
      # follows whichever it was. With neither, the glucose itself says what
      # happened, and it needs nothing logged and no loop.
      def body
        return "#{cause} #{say(:body_recovery, med: median_recovery(episodes))}" if cause
        say(:body_glucose, med: median_recovery(rebounded), v: fmt(Stats.median(peaks)), unit: unit)
      end

      def cause
        @cause ||= if gate_met?
          say(:body, g1: to_five(treated_up), m: Words.number(stayed_down.length), g2: to_five(treated_down))
        elsif loop_gate?(carrying, rebounded.length)
          say(:body_iob, j: Words.number(carrying.length), **iob_words(carrying))
        end
      end

      # How high each of them went, in the two hours from the first reading
      # above range.
      def peaks
        rebounded.map do |episode|
          from = episode.rebound_at
          context.readings_touching(from, from + Thresholds::REBOUND_WINDOW).map { it[:value] }.max
        end
      end

      # From going low to the first reading back in range, over the lows that
      # came back. A low that turned into a high always did, so there are at
      # least `THRESHOLD` of them.
      def median_recovery(lows)
        minutes = lows.select(&:recovery_at).map { (it.recovery_at - it.start_at) / 60 }
        [ (Stats.median(minutes) / MINUTE_STEP).round, 1 ].max * MINUTE_STEP
      end

      # At the moment the high arrived, not at the low: the question is what was
      # still on its way while the glucose was already going up.
      def carrying
        @carrying ||= loop_carrying(rebounded.map { [ it.day, it.rebound_at ] })
      end

      # Nobody weighs a low's treatment to the gram, so neither does the
      # sentence about it.
      def to_five(values) = (Stats.median(values) / GRAM_STEP).round * GRAM_STEP

      def counterweight_line = counterweight(stayed_down.length)

      # ---- the rows ---------------------------------------------------------

      def row_for(episode)
        source_row(episode.day,
                   note: note(:rebound, t1: Words.clock(episode.minute),
                              v2: fmt(episode.rebound_value), unit: unit,
                              t2: Words.clock(minute_of(episode.rebound_at))),
                   meta: meta(:gap, gap: Words.gap(gap_minutes(episode))),
                   focus: { minute: minute_of(episode.rebound_at), value: episode.rebound_value })
      end

      def gap_minutes(episode) = ((episode.rebound_at - episode.nadir[:at]) / 60).round

      def minute_of(at) = context.zones.clock_minute(at)
    end
  end
end
