module Insights
  module Rules
    # 2. Lows on more than one day.
    #
    # The rewrite (SPEC §9): the title names the moment and the hours rather
    # than the count alone, and the body says what came *before* the lows — the
    # last thing that could have caused one. A person already knows they went
    # low; what they cannot see is the pattern in front of it.
    #
    # The title counts what it can stand behind. When every low day fell in the
    # part it names, the count is the low days; when only some did, it says how
    # many of them (`Context#lasting_low_tally`), and
    # never writes the count of all of them next to the hours of one part. The
    # rows underneath stay every low day, each at its deepest reading, which is
    # what their lead promises. And it names hours only when more than half of
    # the low days share a part: with two low days in two parts it names none,
    # because "one of your two low days was between 11 and 12" is as true of
    # either.
    #
    # A low counts here when it lasted a quarter of an hour or went under 3.0.
    # The card above counts every one, so when that leaves a day out the body
    # says so.
    class LowDays < Base
      def self.lane = :lows

      THRESHOLD = 2

      def call
        days = context.lasting_low_days.length
        return nil if days < THRESHOLD

        candidate(
          rank: 60 + days,
          dot: :low,
          group: :lows,
          subject: named? ? Words::SINGLE[part] : "spread",
          window: named? ? Words::EXPWIN[part] : "all",
          title: title(days),
          body: -> { body },
          ask: ask(days)
        )
      end

      # Every low day, newest first, each shown at its deepest point.
      def evidence
        rows = context.lasting_low_days.reverse.map { row_for(it) }
        sources(:low_days, rows, counter: counterweight_line, **limit_words)
      end

      private

      # ---- the moment -------------------------------------------------------

      def tally = @tally ||= context.lasting_low_tally
      def part = tally[:part]

      # Whether there is a part to name at all: more than half of the low days
      # in it (`Context#lasting_low_tally`), and an episode inside it to take the
      # hours from. Two low days in two parts, or a 2-2 split, have no part, and
      # a title that named the earlier one would be as true of the other. The
      # title, the clinic question and the experiment all ask this one question,
      # so they cannot name different things.
      def named? = tally[:named] && hours_span.present?

      def at_night? = named? && part.zero?

      def noun = at_night? ? "night" : "day"

      # The episodes in the part the lows mostly fell in, and the hours they
      # span — clamped to the part, so a stray nadir cannot widen the sentence
      # past the window it is about.
      def hours_span
        hours = part_episodes.map { it.minute / 60 }
        return nil if hours.empty?
        window = Context::PART_HOURS[part]
        [ [ hours.min, window.first ].max, [ hours.max + 1, window.last ].min ]
      end

      def part_episodes = @part_episodes ||= context.lasting_lows.select { it.part == part }

      # Every low day fell in the part, so the count of low days is the count
      # of days in it.
      def all_in_part? = tally[:count] == tally[:days]

      def title(days)
        return say(:title_fallback, n: worded(days), period: period_phrase, low: fmt(context.low)) unless named?

        # "between 2 and 5 am", but "between 11 am and 1 pm": the meridiem is
        # dropped from the first only when both share it (SPEC §4.9).
        from, to = Clock.hour_pair(*hours_span)
        if all_in_part?
          say(:title, n: worded(days), noun: noun.pluralize(days), period: period_phrase,
                      low: fmt(context.low), from: from, to: to)
        else
          say(:title_some, count: tally[:count], k: worded(tally[:count]), n: Words.number(days),
                           period: period_phrase, from: from, to: to)
        end
      end

      # The clinic question quotes the title's numbers, so the two cannot
      # disagree in front of a nurse.
      def ask(days)
        return say(:ask_spread, n: Words.number(days), period_word: period) unless named?

        return say(:ask_night, k: Words.number(tally[:count]), period_word: period) if at_night?

        part_name = Context::DAY_WINDOWS[part][:name]
        return say(:ask, n: Words.number(days), period_word: period, when: part_name) if all_in_part?

        say(:ask_some, n: Words.number(days), period_word: period, when: part_name,
                       k: Words.number(tally[:count]))
      end

      # ---- the lever --------------------------------------------------------

      # What came before each low: the last real bolus in the three hours before
      # it, or an exercise adjustment that started in the same window.
      def leading_class(episode)
        from = episode.nadir[:at] - Thresholds::RECOVERY_WINDOW
        # `hand_boluses` is the same filter applied once for the whole period
        # rather than once per episode, and it is chronological, so `last` is
        # still the latest dose in the window.
        bolus = context.hand_boluses.select { in_window?(it[:at], from, episode.nadir[:at]) }.last
        return [ bolus_kind(bolus), bolus ] if bolus

        exercise = context.exercise_adjustments.find { in_window?(it[:at], from, episode.nadir[:at]) }
        exercise ? [ "exercise", exercise ] : [ "none", nil ]
      end

      # Somebody who logs no carbs has no grams beside their dinner bolus
      # either, and calling it a correction would be untrue.
      def bolus_kind(bolus) = context.counts_carbs? ? context.bolus_class(bolus) : "bolus"

      def in_window?(at, from, to) = at >= from && at <= to

      # `[episode, kind, what]` — the episode stays, because the sentence counts
      # nights and only the episode knows which night it was on.
      def leads
        @leads ||= episodes.map { |episode| [ episode, *leading_class(episode) ] }
      end

      # The top class, and never "none": a low nobody can name a cause for is
      # what the counterweight is for.
      def lever
        @lever ||= begin
          named = leads.reject { it[1] == "none" }
          counts = named.group_by { it[1] }.transform_values(&:length)
          top = counts.max_by { |kind, n| [ n, -%w[correction meal bolus exercise].index(kind) ] }&.first
          top && [ top, named.select { it[1] == top } ]
        end
      end

      def gate_met?
        total = episodes.length
        return false if total < 3 || lever.nil?
        lever.last.length.to_f / total >= 0.5
      end

      def cut_nights = @cut_nights ||= cut.map(&:day).uniq.length

      # Logged first — a dose or an exercise adjustment somebody entered — then
      # the loop's own numbers, then the denominator (SPEC §9). At night the
      # basal the loop had already cut comes before all of it: a low that came
      # anyway is not one anybody could have dosed their way out of.
      #
      # A low under 3.0 is said before any of it, and the dips left out after.
      # The denominator is on the grey line under the rows, so it is only the
      # body when nothing else is.
      def body
        said = [ very_low_line, cause ].compact
        said << counterweight_line if said.empty?
        said << say(:left_out, **limit_words) if left_out.any?
        said.join(" ")
      end

      def cause
        return cut_body if at_night? && cut_gate?
        return logged_body if gate_met?
        loop_body
      end

      def very_low_line
        nights = episodes.select(&:very_low?).map(&:day).uniq.length
        say(:body_very_low, j: Words.number(nights), **limit_words) if nights.positive?
      end

      def left_out = context.low_days - context.lasting_low_days

      def limit_words
        { minutes: Thresholds::LOW_MIN_MINUTES, very_low: fmt(Glucose::Buckets::VERY_LOW_MGDL), unit: unit }
      end

      # Every count in the body is nights, because the title's is: two lows on
      # one night are one night in front of the reader, and "six of them" over
      # "four nights" is a sentence that cannot be true.
      def nights_of(found) = found.map { it.first.day }.uniq.length

      def logged_body
        kind, found = lever
        return say(:body_exercise, j: worded(nights_of(found))) if kind == "exercise"

        earliest = found.map { it[2][:minute] / 60 }.min
        say(:"body_#{kind}", j: worded(nights_of(found)), h: Words.hour(earliest))
      end

      # The lows the title is about. With a part named that is its lows, on the
      # days filed under it: "13 of your 17 low days were between 3 and 6 am"
      # cannot be followed by "on 16 of them".
      def episodes
        @episodes ||= if named?
          part_episodes.select { context.lasting_low_parts[it.day] == part }
        else
          context.lasting_lows
        end
      end

      def carrying = @carrying ||= loop_carrying(episodes.map { [ it.day, it.start_at ] })

      def cut = @cut ||= episodes.select { basal_cut_before?(it.nadir[:at]) }

      def cut_gate? = loop_gate?(cut, episodes.length)
      def cut_body = say(:body_cut, j: Words.number(cut_nights))

      # What the loop still had working, then whether it had already given up.
      def loop_body
        @loop_body ||= if loop_gate?(carrying, episodes.length)
          say(:body_iob, j: Words.number(nights_in(carrying)), **iob_words(carrying))
        elsif cut_gate?
          cut_body
        end
      end

      def counterweight_line
        counterweight(days_with_data - context.low_days.length,
                      noun: noun.pluralize(days_with_data - context.low_days.length), **low_words)
      end

      def worded(n) = Words.cap(Words.number(n))

      def period_phrase = Words.period_phrase(context.window)

      def row_for(day)
        dip = context.lasting_lows.select { it.day == day }.map(&:nadir).min_by { [ it[:value], it[:minute] ] }
        source_row(day, note: note(:low_at, t: Words.clock(dip[:minute])),
                   meta: meta(:down_to, v: fmt(dip[:value]), unit: unit), focus: dip)
      end
    end
  end
end
