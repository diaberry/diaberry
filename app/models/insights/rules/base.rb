module Insights
  module Rules
    class Base
      TONES = %i[high low good note warn].freeze

      def self.key = name.demodulize.underscore

      # Which of the three spots a rule competes for (SPEC §9).
      LANES = %i[lows highs useful].freeze
      def self.lane = :useful

      # `skip` is the subjects the person has ignored: a rule that can be about
      # more than one thing looks past them to the next.
      def initialize(context, skip: [])
        @context = context
        @skip = skip
      end

      # Rules return a Candidate or nil.
      def call = nil

      # The days behind the claim (SPEC §8.4.2). Rules that name days override
      # this; "no lows" has no days to show, and says nothing rather than
      # inventing something to open.
      def evidence = nil

      private

      attr_reader :context, :skip

      # `body:` may be a string or something callable. Every rule whose body
      # runs a lever passes the lever, not its answer, so a rule the engine
      # drops never pays for a sentence nobody reads.
      def candidate(rank:, dot:, title:, body:, ask: nil, group: nil, subject: "", window: "all",
                    explains: false, joins: nil, cause: nil)
        raise ArgumentError, "unknown tone #{dot}" unless TONES.include?(dot)
        Candidate.new(rule: self.class.key, rank: rank, tone: dot, title: title,
                      body_source: body, ask: ask, group: group, subject: subject,
                      window: window, lane: self.class.lane, explains: explains,
                      joins: joins, cause_source: cause,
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
      # with it ("One day was steady") can carry `one:` and `other:`. None is
      # not worth a line: "Zero mornings did not climb" is the title again.
      def counterweight(count = nil, **vars)
        return if count&.zero?
        unless count.nil?
          vars[:m] = Words.cap(Words.number(count))
          vars[:count] = count
        end
        I18n.t("patterns.rules.#{self.class.key}.counter", **vars)
      end

      # ---- the loop's own numbers (SPEC §9, the second lever) -------------

      # Most people log carbs; some never will, and a loop gives most of its
      # insulin without a hand on it. When a rule's logged lever cannot fire it
      # asks the loop what it said was working, at each of `moments` — `[day,
      # time]` pairs, the day carried through so a caller can count nights as
      # easily as moments, because a rule whose title counts nights cannot have
      # a body that counts episodes.
      def loop_carrying(moments, units: Thresholds::IOB_LEVER_UNITS)
        found = context.iob_at_each(moments.map(&:last))
        carrying = moments.select { |_, at| found[at] && found[at] >= units }
        usual = context.usual_iob_at(carrying.map(&:last), except: moments.map(&:first))

        carrying.filter_map do |day, at|
          [ day, found[at], usual[at] ] if usual[at] && more_than_usual?(found[at], usual[at])
        end
      end

      def more_than_usual?(iob, usual)
        iob >= usual * Thresholds::IOB_USUAL_TIMES && iob - usual >= Thresholds::IOB_USUAL_GAP
      end

      # The two amounts an on-board sentence says. Insulin debt reads as none.
      def iob_words(hits)
        { u: Words.units(Stats.median(hits.map { it[1] })),
          usual: Words.units([ Stats.median(hits.map(&:last)), 0.0 ].max) }
      end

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
        context.zero_temp_basals.sum { zero_temp_overlap(it, from, at) }
      end

      # A temp basal with no duration has no measurable stretch to count, so it
      # counts for nothing rather than for everything.
      def zero_temp_overlap(temp, from, to)
        started = temp[:at]
        ended = started + temp[:duration_min].to_i.minutes
        [ [ ended, to ].min - [ started, from ].max, 0 ].max / 60.0
      end

      def basal_cut_before?(at)
        zero_temp_minutes_before(at) >= Thresholds::ZERO_TEMP_MINUTES
      end

      # Whether these lows are at least half of the low days: a cause for one low
      # in five is worth a row, not the first one.
      def explains_lows?(episodes)
        days = context.lasting_low_days
        return false if days.length < LowDays::THRESHOLD
        explained = episodes.map(&:day).uniq.length
        explained >= days.length * Thresholds::LOWS_EXPLAINED
      end

      # Often enough to be a pattern rather than chance: a fair share of the
      # times it could have happened.
      def fair_share?(hits, total) = hits >= total * Thresholds::FOLLOWED_SHARE

      def low_words = { low: fmt(context.low), unit: unit }

      def day_tir(day) = context.stats_by_day[day]&.tir

      # Days in the period that hold at least one reading.
      def days_with_data = context.aggregate.days_with_data
    end
  end
end
