module Insights
  module Rules
    # 8. Big doses that end low.
    #
    # The rewrite (SPEC §9): the title counted low *readings* while the rows
    # counted *boluses*, so it said "18 lows landed within three hours of a
    # large bolus" over three rows. It now counts the pairs the rows are, names
    # the size a bolus has to reach, and the body asks the only useful question
    # about a dose that ended low: how much food was it covering.
    class LowsAfterBigBoluses < Base
      THRESHOLD = 3
      WITHIN = 3.hours
      LARGE_MULTIPLE = 1.5
      LEVER_PER_SIDE = 3
      GRAM_STEP = 5

      def call
        return nil if ended_low.length < THRESHOLD

        candidate(
          rank: 35 + ended_low.length * 3,
          dot: :low,
          title: say(:title, k: Words.cap(Words.number(ended_low.length)),
                             n: Words.number(large_doses.length),
                             u: Words.units(large_threshold)),
          body: body,
          ask: say(:ask, k: Words.cap(Words.number(ended_low.length)))
        )
      end

      # One row per big bolus that was followed by a low, newest first, with
      # the dot on the low. The counterweight is the big boluses that were not.
      def evidence
        rows = ended_low.reverse.map { |dose, episode| row_for(dose, episode) }
        sources(:lows_after_big_boluses, rows, counter: counterweight_line)
      end

      private

      # ---- the pairs --------------------------------------------------------

      # Every large bolus with the low that followed it inside three hours; the
      # unit the whole rule counts in, so the title and the rows cannot drift.
      def ended_low
        @ended_low ||= large_doses.filter_map { |dose| following_low(dose)&.then { [ dose, it ] } }
      end

      def stayed_up = @stayed_up ||= large_doses.length - ended_low.length

      def following_low(dose)
        context.low_episodes.find { it.start_at > dose[:at] && it.start_at <= dose[:at] + WITHIN }
      end

      # Large is relative to this person's own doses, so a unit and a half of
      # correction is not measured against somebody else's dinner — and
      # relative to the doses **they** gave. A loop hands itself insulin in
      # fractions all day; on a seeded pump the median of every bolus is 0.28 U
      # and "large" comes out at 0.4, which is not a word anyone would use for
      # it. The same reason `meal_bolus` and the `low_days` lever leave SMBs
      # out (LOGIC §1.5).
      def hand_doses
        @hand_doses ||= context.boluses.reject { it[:automatic] }
                               .select { it[:units] >= Thresholds::BOLUS_MIN_UNITS }
      end

      def large_threshold = @large_threshold ||= median_units * LARGE_MULTIPLE

      def median_units
        return 0.0 if hand_doses.length < 3
        units = hand_doses.map { it[:units] }.sort
        [ units[units.length / 2].to_f, 0.0 ].max
      end

      def large_doses
        @large_doses ||= large_threshold.zero? ? [] :
          hand_doses.select { it[:units] >= large_threshold }
      end

      # ---- the lever --------------------------------------------------------

      # What the dose was covering. A big bolus for a big meal is a big bolus;
      # a big bolus for nothing much is a different story.
      def grams_for(doses) = doses.map { context.carbs_near(it[:at]) }.select(&:positive?)

      def grams_low = @grams_low ||= grams_for(ended_low.map(&:first))
      def grams_fine = @grams_fine ||= grams_for(large_doses - ended_low.map(&:first))

      def gate_met?
        grams_low.length >= LEVER_PER_SIDE && grams_fine.length >= LEVER_PER_SIDE
      end

      # Logged first — what the dose was covering — then what the loop said was
      # still working when the low began, then the denominator (SPEC §9).
      def body
        if gate_met?
          # Mid-sentence here ("The three that…"), unlike the title's own count.
          return say(:body, k: Words.number(ended_low.length), g1: to_five(grams_low),
                            m: Words.number(stayed_up), g2: to_five(grams_fine))
        end
        return counterweight_line unless loop_gate?(carrying, ended_low.length)

        say(:body_iob, j: Words.number(carrying.length), u: Words.units(Stats.median(carrying)))
      end

      # After a large dose the bar is higher: a unit still working is ordinary,
      # two is the thing worth saying (LOGIC §5.13).
      def carrying
        @carrying ||= loop_carrying(ended_low.map { |_, episode| [ episode.day, episode.start_at ] },
                                    units: Thresholds::IOB_LEVER_BIG_UNITS)
      end

      def to_five(values) = (Stats.median(values) / GRAM_STEP).round * GRAM_STEP

      def counterweight_line = counterweight(stayed_up)

      def row_for(dose, episode)
        source_row(episode.day,
                   note: note(:big_bolus, u: Words.units(dose[:units]),
                              t1: Words.clock(dose[:minute]), t2: Words.clock(episode.minute)),
                   meta: meta(:gap, gap: Words.gap(((episode.nadir[:at] - dose[:at]) / 60).round)),
                   focus: episode.nadir)
      end
    end
  end
end
