module Insights
  module Rules
    # 19. A preset that keeps ending in a low.
    #
    # A preset is a decision somebody made once and has been living with ever
    # since. It is only worth a row when the same hours go better without it:
    # somebody who goes low most nights goes low on most nights with "Sleep" on,
    # and the preset has nothing to do with it. Shares `:presets` with
    # `ExerciseAfterglow`.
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
          title: say(:title, label: winner, k: hits.length, n: uses.length),
          body: -> { body },
          ask: say(:ask, label: winner, k: Words.number(hits.length),
                         n: Words.number(uses.length))
        )
      end

      # Every use of that preset, newest first, whether or not it ended low.
      def evidence
        return nil if winner.nil?
        sources(:presets_that_end_low, uses.reverse.map { row_for(it) },
                counter: what_it_sets, label: winner)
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
      def low_after(use) = low_from(use[:at], length_of(use))

      def low_from(at, length)
        context.lasting_low_between(at + Thresholds::PRESET_LEAD_MINUTES.minutes, at + length + AFTER)
      end

      def length_of(use)
        use[:duration_min].to_i.positive? ? use[:duration_min].minutes : OPEN_ENDED
      end

      def winner
        return @winner if defined?(@winner)
        @winner = by_label.keys.select { stands_out?(it) }.max_by { share_low(it) }
      end

      def stands_out?(label)
        with = share_low(label)
        return false if with < SHARE
        without = quiet_days(label)
        return false if without.length < Thresholds::PRESET_QUIET_DAYS

        usual = without.count(true).to_f / without.length
        with >= usual * Thresholds::PRESET_TIMES && with - usual >= Thresholds::PRESET_GAP
      end

      def share_low(label)
        rows = by_label.fetch(label)
        rows.count { low_after(it) }.to_f / rows.length
      end

      # ---- the same hours without it -----------------------------------------

      # One true or false for each day the preset was not on at that time: did
      # the same hours end low? A day is asked about the clock time and the
      # length of one of the uses, each use in turn, so a preset used at three
      # different hours is compared with those three.
      def quiet_days(label)
        @quiet_days ||= {}
        @quiet_days[label] ||= begin
          rows = by_label.fetch(label).sort_by { it[:at] }
          spans = rows.map { [ it[:at], it[:at] + length_of(it) + AFTER ] }
          context.dates.each_with_index.map { |day, index|
            use = rows[index % rows.length]
            at = context.zones.bounds(day).first + use[:minute].minutes
            ending = at + length_of(use) + AFTER
            next if spans.any? { |from, to| from <= ending && to >= at }
            next unless seen?(day) && seen?(context.zones.day_of(ending))
            low_from(at, length_of(use)).present?
          }.compact
        end
      end

      # Hours that run past the end of the period were not seen either.
      def seen?(day) = context.readings_by_day.key?(day)

      def uses = @uses ||= by_label.fetch(winner, []).sort_by { it[:at] }
      def hits = @hits ||= uses.select { low_after(it) }

      def body
        without = quiet_days(winner)
        return say(:body_never) if without.none?
        say(:body, k: without.count(true), n: without.length)
      end

      # What the preset actually sets, off the row the app uploaded, because
      # nobody remembers. One that carries neither a target nor a percentage has
      # nothing to say about itself.
      def what_it_sets
        row = uses.find { it[:target_low].present? || it[:percentage].present? }
        return if row.nil?

        target, pct = row[:target_low], row[:percentage]
        return say(:sets_both, target: fmt(target), unit: unit, pct: pct.round) if target && pct
        return say(:sets_target, target: fmt(target), unit: unit) if target

        say(:sets_percentage, pct: pct.round)
      end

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
