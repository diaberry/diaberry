module Insights
  module Rules
    class Base
      TONES = %i[high low good note warn].freeze

      def self.key = name.demodulize.underscore

      def initialize(context)
        @context = context
      end

      # Rules return a Candidate or nil.
      def call = nil

      # The days behind the claim (SPEC §8.4.2). Rules that name days override
      # this; two of them — "no lows" and the sensor warning about the numbers
      # themselves — have no days to show, and say nothing rather than
      # inventing something to open.
      def evidence = nil

      private

      attr_reader :context

      def candidate(rank:, dot:, title:, body:, ask: nil, group: nil, subject: "", window: "all")
        raise ArgumentError, "unknown tone #{dot}" unless TONES.include?(dot)
        Candidate.new(rule: self.class.key, rank: rank, tone: dot, title: title,
                      body: body, ask: ask, group: group, subject: subject, window: window,
                      evidence_source: -> { evidence })
      end

      # Every sentence a rule says is a template under `patterns.rules.<key>`
      # (SPEC §9), so the copy-laws test can read all of them in one place.
      def say(key, **vars) = I18n.t("patterns.rules.#{self.class.key}.#{key}", **vars)

      def fmt(value) = context.format(value)
      def unit = context.unit_label
      def period = context.period_word
      def pct(value) = value.round

      # ---- building evidence ---------------------------------------------

      # Nil when there are no days to show: the row then has no chevron and
      # does not open.
      def sources(lead_key, rows, counter: nil, **lead_vars)
        return nil if rows.empty?
        Evidence.new(lead: I18n.t("patterns.sources.lead.#{lead_key}", **lead_vars),
                     rows: rows, counterweight: counter)
      end

      def source_row(day, note:, meta: "", focus: nil)
        SourceRow.new(day: day, label: day.strftime("%a %-d %b"), note: note, meta: meta,
                      focus_minute: focus&.dig(:minute), focus_value: focus&.dig(:value))
      end

      def note(key, **vars) = I18n.t("patterns.sources.note.#{key}", **vars)
      def meta(key, **vars) = I18n.t("patterns.sources.meta.#{key}", **vars)

      # The grey line under the rows. `%{m}` is a count in words, capitalised
      # because every one of these strings begins with it (SPEC §9) — and the
      # count goes through as `count:` as well, so a string that has to agree
      # with it ("One day was steady") can carry `one:` and `other:`.
      def counterweight(count = nil, **vars)
        unless count.nil?
          vars[:m] = Words.cap(Words.number(count))
          vars[:count] = count
        end
        I18n.t("patterns.rules.#{self.class.key}.counter", **vars)
      end

      # ---- the loop's own numbers (SPEC §9, the second lever) -------------

      # Most people log carbs; some never will, and a loop gives most of its
      # insulin without a hand on it. When a rule's logged lever cannot fire it
      # asks the loop what it said was working. `moments` are `[day, time]`
      # pairs — the day so the read stays bounded to the days the rule is
      # already showing (SPEC §11.2). The answer is what the loop said at each
      # of them, keeping only the ones carrying enough to be worth a sentence.
      # Returns `[day, iob]` for the moments the loop was carrying enough at, so
      # a caller can count nights as easily as moments — a rule whose title
      # counts nights cannot have a body that counts episodes.
      def loop_carrying(moments, units: Thresholds::IOB_LEVER_UNITS)
        days = moments.map(&:first).uniq
        moments.filter_map do |day, at|
          iob = context.iob_at(at, days: days)
          [ day, iob ] if iob && iob >= units
        end
      end

      def median_iob(hits) = Words.units(Stats.median(hits.map(&:last)))

      def nights_in(hits) = hits.map(&:first).uniq.length

      # A day whose `on_board_samples` are empty contributes nothing, so the
      # gate fails honestly for somebody with no loop rather than firing on two
      # coincidences.
      def loop_gate?(hits, total)
        total >= Thresholds::LOOP_LEVER_MOMENTS && hits.length.to_f / total >= 0.5
      end

      # Minutes of zero basal in the two hours before a moment, summed over
      # every temp basal reaching into them: two half-hour suspends in a row are
      # an hour. Shared by the rules that ask whether the loop had already given
      # up before a low (SPEC §9).
      def zero_temp_minutes_before(at)
        from = at - Thresholds::ZERO_TEMP_WINDOW
        context.temp_basals.sum { zero_temp_overlap(it, from, at) }
      end

      # A temp basal with no duration has no measurable stretch to count, so it
      # counts for nothing rather than for everything.
      def zero_temp_overlap(temp, from, to)
        return 0.0 unless temp[:rate]&.zero?

        started = temp[:at]
        ended = started + temp[:duration_min].to_i.minutes
        [ [ ended, to ].min - [ started, from ].max, 0 ].max / 60.0
      end

      def basal_cut_before?(at)
        zero_temp_minutes_before(at) >= Thresholds::ZERO_TEMP_MINUTES
      end

      def low_words = { low: fmt(context.low), unit: unit }

      def day_tir(day) = context.stats_by_day[day]&.tir

      # Days in the period that hold at least one reading.
      def days_with_data = context.aggregate.days_with_data
    end
  end
end
