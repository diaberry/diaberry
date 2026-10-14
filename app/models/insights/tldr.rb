module Insights
  # The card at the top of Patterns (SPEC §8.4.1): one word, one comparison
  # sentence, one line of numbers, and on a narrow screen one bar for the day.
  # It answers "how am I doing?" before the person has to assemble the answer
  # from a list.
  #
  # There is no score. A grade out of a hundred is a judgment about a person,
  # it hides which number moved, and nobody can explain it. The card says a
  # direction and then names what moved — which is also the only thing anyone
  # can act on.
  #
  # Two `day_stats` aggregates and the two windows' `hourly` columns. No raw
  # readings, either period (SPEC §11.2).
  class Tldr
    T = Thresholds

    SEAL_FILL = {
      improvement: "var(--green-500)",
      stable: "var(--ink-400)",
      change: "var(--status-amber)",
      cant_say: "var(--ink-400)",
      no_before: "var(--ink-400)"
    }.freeze

    PILL = { improvement: "Improvement", stable: "Stable", change: "Change" }.freeze

    # The order is the tie-break: time in range, then time low (SPEC §8.4.1).
    LEADS = [
      { key: :tir, threshold: T::TLDR_TIR, down: "tir_down", up: "tir_up" },
      { key: :low, threshold: T::TLDR_LOW, down: "low_down", up: "low_up" }
    ].freeze

    GREY_FILL = "var(--ink-300)".freeze

    # The day as three shares, in the order the number line reads. `delta` is
    # the whole points moved since the period before, signed, or nil when there
    # is nothing to compare or the move is too small to draw; `tone` is `:good`
    # when the number moved the good way and `:warn` the other way.
    Part = Struct.new(:key, :label, :value, :delta, :tone, :fill, :change_label, keyword_init: true) do
      def up? = delta.to_i.positive?
      def down? = delta.to_i.negative?
    end

    # Which way is good for each share, and the bucket the diary colours it by.
    GOOD_UP = { tir: true, high: false, low: false }.freeze
    SHARE_BUCKET = { low: :low, tir: :target, high: :high }.freeze

    # `shown_rules` is which pattern rows the tab is about to draw underneath
    # this card. The card's lows sentence and `overnight_lows`' title are the
    # same sentence when the lows are overnight (SPEC §8.4.1, §9 rule 13), and a
    # summary that repeats the row ten centimetres below it reads as a stutter,
    # so the card gives the sentence up rather than the row.
    def initialize(context, shown_rules: [])
      @context = context
      @shown_rules = Array(shown_rules).map(&:to_s)
    end

    def any? = aggregate.any?

    # ---- the state ------------------------------------------------------

    def state
      @state ||=
        if cant_say? then :cant_say
        elsif !previous.any? then :no_before
        elsif bad? then :change
        elsif good? then :improvement
        else :stable
        end
    end

    def seal_fill = SEAL_FILL.fetch(state)

    # Absent in both grey states: a card that names a direction over data it
    # did not see is worse than a card that admits it.
    def pill = PILL[state]

    def aria_label = pill || I18n.t("patterns.tldr.seal_label")

    # ---- the sentences --------------------------------------------------

    def headline
      case state
      when :cant_say
        t("cant_say.headline", off: (100 - aggregate.sensor_pct).round)
      when :no_before
        t("no_before.headline")
      else
        lead + lows_clause
      end
    end

    def facts
      case state
      when :cant_say then t("cant_say.facts")
      when :no_before then join(t("no_before.facts", **first_facts_vars), lows_sentence)
      else join(t("facts.first", **first_facts_vars), lows_sentence)
      end
    end

    def lead
      chosen = winner
      return t("lead.same", cmp: comparison) if chosen.nil?
      key = delta(chosen[:key]).negative? ? chosen[:down] : chosen[:up]
      t("lead.#{key}", cmp: comparison)
    end

    def join(*parts) = parts.compact_blank.join(" ")

    def lows_clause
      return t("lows.none") if lows.zero?
      return t("lows.spread") unless concentrated?
      t("lows.#{moved? ? 'moved' : 'still'}_#{state == :improvement ? 'but' : 'and'}",
        when: Words::WHEN[low_part])
    end

    # ---- the parts ------------------------------------------------------

    def parts
      @parts ||= %i[tir high low].map { part(it) }
    end

    # The whole day in one bar, low on the left as the rail's tile draws it, so
    # the bar stands in for that tile where the rail is not beside the card.
    # Always full, because it is the whole day: nothing on it ever looks empty.
    def day_bar
      %i[low tir high].map do |key|
        [ share(key), grey? ? GREY_FILL : Glucose::Buckets.fill(SHARE_BUCKET.fetch(key)) ]
      end
    end

    def day_bar_label
      by_key = parts.index_by(&:key)
      t("day_bar", tir: by_key[:tir].value, high: by_key[:high].value, low: by_key[:low].value)
    end

    private

    attr_reader :context

    def aggregate = context.aggregate
    def previous = @previous ||= context.previous_aggregate || Glucose::Aggregate.new([])
    def window = context.window
    def comparison = window.comparison_label

    def t(key, **vars) = I18n.t("patterns.tldr.#{key}", **vars)

    def cant_say?
      aggregate.sensor_pct < T::CANT_SAY_SENSOR || aggregate.days_with_data < T::CANT_SAY_DAYS
    end

    def delta(key)
      @deltas ||= {
        tir: aggregate.tir - previous.tir,
        high: aggregate.pct_high_total - previous.pct_high_total,
        low: aggregate.pct_low_total - previous.pct_low_total
      }
      @deltas.fetch(key)
    end

    # Time low rising is a change; time in range rising is not. Either of the
    # two can force the state on its own — a sensor-wear drop that lifts time in
    # range must not be allowed to hide more lows. Time high is not a third
    # input: it mirrors time in range, so it would count the same move twice.
    def good?
      delta(:tir) >= T::TLDR_TIR || delta(:low) <= -T::TLDR_LOW
    end

    def bad?
      delta(:tir) <= -T::TLDR_TIR || delta(:low) >= T::TLDR_LOW
    end

    # The input that moved furthest as a multiple of its own threshold. Not the
    # goodness of the move: a `change` whose time in range rose more than its
    # lows did still leads with time in range, and the clause names the lows.
    def winner
      crossed = LEADS.each_with_index.select { |lead, _| delta(lead[:key]).abs >= lead[:threshold] }
      return nil if crossed.empty?
      crossed.max_by { |lead, index| [ delta(lead[:key]).abs / lead[:threshold], -index ] }.first
    end

    # ---- the lows, from `hourly`, both periods --------------------------

    # `Context#low_part_tally` is the same definition for both periods, so
    # "moved to" compares like with like and the previous period is never read
    # raw (SPEC §11.2).
    def now  = @now  ||= context.low_part_tally(context.day_stats)
    def prev = @prev ||= context.low_part_tally(context.previous_stats)

    def lows = now[:days]
    def low_part = now[:part]
    def low_count = now[:count]

    def concentrated? = low_count.to_f / lows >= 0.5

    # One low in the previous period is not a habit to have moved away from.
    def moved? = prev[:days] < 2 || prev[:part] != low_part

    def first_facts_vars
      { tir: aggregate.tir.round, period: window.period_word, move: tir_move }
    end

    def tir_move
      d = delta(:tir)
      return t("facts.move_level") if d.abs < 1
      t("facts.move_#{d.positive? ? 'up' : 'down'}", n: Words.number(d.abs.round))
    end

    # The row says it, so the card does not.
    def row_says_it? = low_part.zero? && @shown_rules.include?("overnight_lows")

    def lows_sentence
      return t("facts.none", low: context.format(context.low), unit: context.unit_label) if lows.zero?
      return nil if row_says_it?
      span = Words::SPAN[low_part]
      if low_count == lows
        return t("facts.one", span: span) if lows == 1
        t("facts.all", n: Words.number(lows), span: span)
      elsif low_count == 1
        t("facts.some_one", n: Words.number(lows), span: span)
      else
        t("facts.some", k: Words.cap(Words.number(low_count)), n: Words.number(lows), span: span)
      end
    end

    # ---- part plumbing --------------------------------------------------

    def share(key)
      case key
      when :tir then aggregate.tir
      when :high then aggregate.pct_high_total
      else aggregate.pct_low_total
      end
    end

    def grey? = state == :cant_say || state == :no_before

    # A share above nothing and under half a point is not "0%": the person had
    # time there, and a zero says they did not.
    def share_text(value)
      value.positive? && value < 0.5 ? "<1%" : "#{value.round}%"
    end

    def part(key)
      moved = grey? ? nil : delta(key)
      moved = nil if moved && moved.abs < T::BAR_DELTA_SHOWN
      moved = moved&.round
      tone = moved && ((moved.positive? == GOOD_UP.fetch(key)) ? :good : :warn)
      Part.new(key: key, label: t("parts.#{key}"), value: share_text(share(key)),
               delta: moved, tone: tone,
               fill: grey? ? GREY_FILL : Glucose::Buckets.fill(SHARE_BUCKET.fetch(key)),
               change_label: moved && t("change.#{moved.positive? ? 'up' : 'down'}_#{tone}", n: moved.abs))
    end
  end
end
