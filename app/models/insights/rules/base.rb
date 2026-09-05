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

      def low_words = { low: fmt(context.low), unit: unit }

      def day_tir(day) = context.stats_by_day[day]&.tir

      # Days in the period that hold at least one reading.
      def days_with_data = context.aggregate.days_with_data
    end
  end
end
