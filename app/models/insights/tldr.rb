module Insights
  # The card at the top of Patterns (SPEC §8.4.1): one word, one comparison
  # sentence, one line of numbers, three bars. It answers "how am I doing?"
  # before the person has to assemble the answer from a list.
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

    PARTS = Context::DAY_WINDOWS.map { (it[:from]...it[:to]) }.freeze

    SEAL_FILL = {
      improvement: "var(--green-500)",
      stable: "var(--ink-400)",
      change: "var(--status-amber)",
      cant_say: "var(--ink-400)",
      no_before: "var(--ink-400)"
    }.freeze

    PILL = { improvement: "Improvement", stable: "Stable", change: "Change" }.freeze

    # The order is the tie-break: CV first, then time in range, then time low
    # (SPEC §8.4.1). Two inputs that crossed by the same multiple of their
    # threshold are the same size of news, and steadiness is the one a person
    # can least easily see for themselves.
    LEADS = [
      { key: :cv,  threshold: T::TLDR_CV,  down: "cv_down",  up: "cv_up" },
      { key: :tir, threshold: T::TLDR_TIR, down: "tir_down", up: "tir_up" },
      { key: :low, threshold: T::TLDR_LOW, down: "low_down", up: "low_up" }
    ].freeze

    Bar = Struct.new(:key, :label, :value, :width, :fill, :delta, :tone, keyword_init: true)

    def initialize(context)
      @context = context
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
      when :no_before then "#{t('no_before.facts', **first_facts_vars)} #{lows_sentence}"
      else "#{t('facts.first', **first_facts_vars)} #{lows_sentence}"
      end
    end

    def lead
      chosen = winner
      return t("lead.same", cmp: comparison) if chosen.nil?
      key = delta(chosen[:key]).negative? ? chosen[:down] : chosen[:up]
      t("lead.#{key}", cmp: comparison)
    end

    def lows_clause
      return t("lows.none") if lows.zero?
      return t("lows.spread") unless concentrated?
      t("lows.#{moved? ? 'moved' : 'still'}_#{state == :improvement ? 'but' : 'and'}",
        when: Words::WHEN[low_part])
    end

    # ---- the bars -------------------------------------------------------

    def bars
      [ bar(:tir, aggregate.tir, aggregate.tir, good_up: true, fill: "var(--green-500)"),
        bar(:low, aggregate.pct_low_total, share_of(aggregate.pct_low_total, 10),
            good_up: false, fill: "var(--coral-500)"),
        bar(:cv, aggregate.cv, share_of(aggregate.cv, 60), good_up: false,
            fill: "var(--blue-500)") ]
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

    # A nil CV means no readings on one side; a missing number has not moved.
    def delta(key)
      @deltas ||= {
        tir: aggregate.tir - previous.tir,
        low: aggregate.pct_low_total - previous.pct_low_total,
        cv: aggregate.cv && previous.cv ? aggregate.cv - previous.cv : 0.0
      }
      @deltas.fetch(key)
    end

    # Time low rising and CV rising are changes; time in range rising is not.
    # Any one of the three can force the state on its own — a sensor-wear drop
    # that lifts time in range must not be allowed to hide more lows.
    def good?
      delta(:tir) >= T::TLDR_TIR || delta(:low) <= -T::TLDR_LOW || delta(:cv) <= -T::TLDR_CV
    end

    def bad?
      delta(:tir) <= -T::TLDR_TIR || delta(:low) >= T::TLDR_LOW || delta(:cv) >= T::TLDR_CV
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

    # A low day is a day whose vector holds a reading below range, and its part
    # is the part of the day holding the most of them (ties to the earlier
    # part). The same definition serves both periods, so "moved to" compares
    # like with like and the previous period is never read raw (SPEC §11.2).
    def low_parts(rows)
      Array(rows).filter_map do |row|
        vector = DayVector.new(row)
        next unless vector.present?
        counts = PARTS.map { vector.below(it) }
        next if counts.sum.zero?
        counts.each_with_index.max_by { |count, index| [ count, -index ] }.last
      end
    end

    def now  = @now  ||= tally(low_parts(context.day_stats))
    def prev = @prev ||= tally(low_parts(context.previous_stats))

    def tally(parts)
      counts = Array.new(PARTS.length, 0)
      parts.each { counts[it] += 1 }
      top = counts.each_with_index.max_by { |count, index| [ count, -index ] }.last
      { days: parts.length, part: top, count: counts[top] }
    end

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

    def lows_sentence
      return t("facts.none", low: context.format(context.low), unit: context.unit_label) if lows.zero?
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

    # ---- bar plumbing ---------------------------------------------------

    def share_of(value, ceiling) = value && value / ceiling.to_f * 100

    def bar(key, value, share, good_up:, fill:)
      d = state == :no_before || value.nil? ? nil : delta(key)
      Bar.new(key: key, label: t("bars.#{key}"),
              value: value.nil? ? "—" : "#{value.round}%",
              width: value.nil? ? 2.0 : share.clamp(2.0, 100.0),
              fill: fill, delta: delta_text(d), tone: delta_tone(d, good_up: good_up))
    end

    def delta_text(d)
      return "—" if d.nil? || d.abs < T::BAR_DELTA_SHOWN
      "#{d.positive? ? '↑' : '↓'}#{d.abs.round}"
    end

    def delta_tone(d, good_up:)
      return :flat if d.nil? || d.abs < T::BAR_DELTA_SHOWN
      (good_up ? d.positive? : d.negative?) ? :good : :warn
    end
  end
end
