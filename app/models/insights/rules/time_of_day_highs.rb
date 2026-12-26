module Insights
  module Rules
    # 1. A part of the day that runs high.
    #
    # The rewrite (SPEC §9): "You run high in the afternoon" is a label, and a
    # label is not something anyone can act on. The title counts the days it
    # was computed from, and the body compares when the meals inside that
    # window were dosed on the days that ran high against the days that did
    # not — which is the one thing about an afternoon a person can move.
    class TimeOfDayHighs < Base
      def self.lane = :highs

      THRESHOLD = 20
      DOSING_GAP = 10  # minutes of difference worth putting in a sentence
      LEVER_MEALS = 3

      def call
        return nil if worst.nil? || worst[:above] < THRESHOLD
        # The window can be a fifth above range with no single day reaching a
        # quarter of it. There is then nothing to open and nothing to count,
        # and a title saying "zero of fourteen" would be worse than silence.
        return nil if source_days.empty?

        candidate(
          rank: worst[:above],
          dot: :high,
          subject: subject_of(worst),
          window: Words::EXPWIN[worst[:index]],
          explains: gate_met?,
          title: title,
          body: -> { cause || counterweight_line },
          cause: -> { cause },
          ask: say(:ask, **words)
        )
      end

      # Every day where a quarter or more of that window was above range,
      # worst first, with the peak marked and whatever was logged inside the
      # window beside it.
      def evidence
        return nil if worst.nil?
        rows = candidates.map { |_, day, peak| row_for(day, peak) }
        sources(:time_of_day_highs, rows, counter: counterweight_line)
      end

      private

      def words
        { name: worst[:name], above: worst[:above], from: worst[:from], to: worst[:to] }
      end

      def worst
        @worst ||= context.day_window_stats.reject { skip.include?(subject_of(it)) }.max_by { it[:above] }
      end

      def subject_of(part) = part[:name].delete_prefix("in the ")

      def plural = Words::PLURAL[worst[:index]]

      def title
        say(:title, k: Words.cap(Words.number(source_days.length)),
                    n: Words.number(days_in_window), plural: plural,
                    from: worst[:from], to: worst[:to])
      end

      # ---- the lever --------------------------------------------------------

      # Only the meals inside the window itself: what was eaten at eight has
      # nothing to say about an afternoon.
      def window_meals = @window_meals ||= context.meals.select { hours.cover?(it[:minute]) }

      def dosing_on(days)
        window_meals.select { days.include?(it[:day]) }
                    .filter_map { context.prebolus_minutes(it) }
      end

      def high_dosing = @high_dosing ||= dosing_on(source_days)
      def other_dosing = @other_dosing ||= dosing_on(other_days)

      def gate_met?
        return false if high_dosing.length < LEVER_MEALS || other_dosing.length < LEVER_MEALS
        (Stats.median(high_dosing) - Stats.median(other_dosing)).abs >= DOSING_GAP
      end

      # Logged first — when the window's meals were dosed — then what the loop
      # still had working at the peak. Nil when neither can, and the row falls
      # back to the denominator (SPEC §9).
      def cause
        if gate_met?
          return say(:body, plural: plural, m: Words.number(days_in_window - source_days.length),
                            high_phrase: Words.dosing(Stats.median(high_dosing)),
                            ok_phrase: Words.dosing(Stats.median(other_dosing)))
        end
        return unless loop_gate?(carrying, source_days.length)

        say(:body_iob, plural: plural, j: Words.number(nights_in(carrying)),
                       **iob_words(carrying))
      end

      # At the peak of each day that ran high: insulin still on its way while
      # the glucose was at its highest is a dose that came too late, not too
      # small.
      def carrying
        @carrying ||= loop_carrying(candidates.map { |_, day, peak| [ day, peak[:at] ] })
      end

      def counterweight_line
        counterweight(days_in_window - source_days.length,
                      plural: plural, single: Words::SINGLE[worst[:index]])
      end

      # ---- the days ---------------------------------------------------------

      def hours = @hours ||= (worst[:from_hour] * 60)...(worst[:to_hour] * 60)

      def days_in_window = window_days.length

      def window_days
        @window_days ||= context.readings_by_day.select { |_, readings|
          readings.any? { hours.cover?(it[:minute]) }
        }.keys
      end

      def source_days = @source_days ||= candidates.map { it[1] }

      def other_days = @other_days ||= window_days - source_days

      # `[share, day, peak]`, worst first. Deliberately not source rows: `call`
      # asks how many days there are, and building seventy-five sentences —
      # with their I18n lookups and their formatting — to count them is work
      # every page render pays for a rule that may not survive the engine.
      # Only `evidence` turns these into rows (SPEC §8.4.2, "evidence is lazy").
      def candidates
        @candidates ||= context.readings_by_day.filter_map { |day, readings|
          inside = readings.select { hours.cover?(it[:minute]) }
          next if inside.empty?

          share = inside.count { it[:value] > context.high }.to_f / inside.length
          next if share < Thresholds::HIGH_WINDOW_SHARE

          [ share, day, inside.max_by { |reading| [ reading[:value], -reading[:minute] ] } ]
        }.sort_by { |share, day, _| [ -share, -day.jd ] }
      end

      def row_for(day, peak)
        source_row(day, note: note(:window_above, pct: (share_of(day) * 100).round),
                   meta: peak_meta(day, peak), focus: peak)
      end

      def share_of(day) = candidates.find { it[1] == day }.first

      def peak_meta(day, peak)
        grams = context.carb_entries.select { it[:day] == day && hours.cover?(it[:minute]) }
                       .sum { it[:carbs].to_f }
        key = grams.positive? ? :peak_with_carbs : :peak_alone
        meta(key, v: fmt(peak[:value]), unit: unit, t: Words.clock(peak[:minute]),
             g: Words.grams(grams))
      end
    end
  end
end
