module Insights
  module Rules
    # 19. A preset that keeps ending in a low.
    #
    # A preset is a decision somebody made once and has been living with ever
    # since. If half its uses end under range it is not the day that is wrong,
    # it is what the preset sets — and the body says what that is, because
    # nobody remembers. Shares `:presets` with `ExerciseAfterglow`.
    class PresetsThatEndLow < Base
      def self.lane = :lows

      USES = 6
      SHARE = 0.5
      AFTER = 2.hours
      OPEN_ENDED = 8.hours

      def call
        return nil if winner.nil?

        candidate(
          rank: 35 + hits.length * 3,
          dot: :low,
          group: :presets,
          explains: explains_lows?(hits.map { low_after(it) }),
          subject: winner.downcase,
          title: say(:title, label: winner, k: Words.number(hits.length),
                             n: Words.number(uses.length)),
          body: -> { body },
          ask: say(:ask, label: winner, k: Words.number(hits.length),
                         n: Words.number(uses.length))
        )
      end

      # Every use of that preset, newest first, whether or not it ended low.
      def evidence
        return nil if winner.nil?
        sources(:presets_that_end_low, uses.reverse.map { row_for(it) },
                counter: counterweight_line, label: winner)
      end

      private

      def by_label
        @by_label ||= context.adjustments.group_by { it[:label].to_s.strip }
                             .reject { |label, rows| label.empty? || rows.length < USES || skip.include?(label.downcase) }
      end

      # A preset runs for as long as it was set for; an open-ended one is given
      # the working day the loop would have given it. The low counts if it
      # started while the preset was on, or in the two hours after it ended —
      # but not in the first half hour, because a preset set on the way down is
      # a response to a low and not a cause of one. Without that, the commonest
      # preset anybody has ("Low treatment", set while already falling) is the
      # one this rule accuses.
      def low_after(use)
        length = use[:duration_min].to_i.positive? ? use[:duration_min].minutes : OPEN_ENDED
        from = use[:at] + Thresholds::PRESET_LEAD_MINUTES.minutes
        deadline = use[:at] + length + AFTER
        context.low_episode_between(from, deadline)
      end

      def winner
        return @winner if defined?(@winner)
        best = by_label.map { |label, rows| [ label, rows.count { low_after(it) }.to_f / rows.length ] }
                       .max_by(&:last)
        @winner = best && best.last >= SHARE ? best.first : nil
      end

      def uses = @uses ||= by_label.fetch(winner, []).sort_by { it[:at] }
      def hits = @hits ||= uses.select { low_after(it) }

      # ---- the lever --------------------------------------------------------

      # What the preset actually sets, off the row the app uploaded. A preset
      # that carries neither a target nor a percentage has nothing to say about
      # itself, and the denominator is the honest answer.
      def body
        row = uses.find { it[:target_low].present? || it[:percentage].present? }
        return counterweight_line if row.nil?

        target, pct = row[:target_low], row[:percentage]
        return say(:body_both, target: fmt(target), unit: unit, pct: pct.round) if target && pct
        return say(:body_target, target: fmt(target), unit: unit) if target

        say(:body_percentage, pct: pct.round)
      end

      def counterweight_line = counterweight(uses.length - hits.length)

      def row_for(use)
        low = low_after(use)
        return clear_row(use) if low.nil?

        source_row(use[:day],
                   note: note(:session_low, label: use[:label], t: Words.clock(use[:minute]),
                              t2: Words.clock(low.minute)),
                   meta: meta(:gap, gap: Words.gap(((low.start_at - use[:at]) / 60).round)),
                   focus: low.nadir)
      end

      def clear_row(use)
        source_row(use[:day],
                   note: note(:preset_clear, label: use[:label], t: Words.clock(use[:minute])))
      end
    end
  end
end
