module Insights
  # The card at the top of Patterns (SPEC §8.4.1): one word, one sentence that
  # says what moved and how much in time, a grey line about the lows, one line
  # of numbers, and on a narrow screen one bar for the day. It answers "how am
  # I doing?" before the person has to assemble the answer from a list.
  #
  # There is no score. A grade out of a hundred is a judgment about a person,
  # it hides which number moved, and nobody can explain it. The card says a
  # direction and then names what moved — which is also the only thing anyone
  # can act on.
  #
  # Two `day_stats` aggregates, the two windows' rows for sensor wear, and this
  # period's `hourly` column for the lows. No raw readings, either period
  # (SPEC §11.2).
  class Tldr
    T = Thresholds

    SEAL_FILL = {
      improvement: "var(--green-500)",
      stable: "var(--ink-400)",
      change: "var(--status-amber)",
      cant_compare: "var(--ink-400)"
    }.freeze

    PILL = { improvement: "Improvement", stable: "Stable", change: "Change" }.freeze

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

    # Every sentence the card can say is a key under `patterns.tldr` in
    # `en.yml`; the test walks these so a typo cannot hide.
    LEAD_KEYS = %i[tir_up tir_down_high tir_down_low low_up low_down same same_short].freeze
    REASONS = %i[few_days sensor_this nothing_before sensor_before].freeze

    # One point of the day is 14.4 minutes: 1440 / 100.
    MINUTES_PER_POINT = 14.4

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
        if reason then :cant_compare
        elsif bad? then :change
        elsif good? then :improvement
        else :stable
        end
    end

    def seal_fill = SEAL_FILL.fetch(state)

    # Absent in the grey state: a card that names a direction over data it did
    # not see is worse than a card that admits it.
    def pill = PILL[state]

    def aria_label = pill || I18n.t("patterns.tldr.seal_label")

    # Why there is nothing to compare, or nil when there is. The first check
    # that fails gives the reason, so the card never blames the sensor for a
    # fortnight that is simply five days old.
    def reason
      return @reason if defined?(@reason)
      @reason =
        if aggregate.days_with_data < T::CANT_SAY_DAYS then :few_days
        elsif wear(context.day_stats, context.dates) < T::CANT_SAY_SENSOR then :sensor_this
        elsif !previous.any? then :nothing_before
        elsif thin_before? then :sensor_before
        end
    end

    # ---- the sentences --------------------------------------------------

    # What moved, then how much of the day that is.
    def headline
      return t("cant_compare.headline", cmp: comparison) if state == :cant_compare
      key = lead_key
      t("lead.#{key}", cmp: comparison, time: Words.duration(lead_minutes(key)))
    end

    # What might be why: the trips and Therapy changes inside the period, in
    # one sentence under the headline. Nil when there are none, and in the grey
    # state, where the headline says there is nothing to compare and a reason
    # beneath it would be a reason for nothing. The view then draws no line.
    def notes
      return @notes if defined?(@notes)
      clauses = state == :cant_compare ? [] : period_notes.clauses
      @notes = (t("notes.includes", things: clauses.to_sentence) if clauses.any?)
    end

    # The grey line: where the lows were, and nothing else, since the number
    # line already says how time in range moved. Nil when the row below says
    # it, and the view then draws no line at all.
    def facts
      state == :cant_compare ? reason_text : lows_sentence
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
    def period_notes = @period_notes ||= PeriodNotes.new(window, zones: context.zones)

    def t(key, **vars) = I18n.t("patterns.tldr.#{key}", **vars)

    # ---- can we compare? ------------------------------------------------

    # Sensor wear over every day of the window, a day with no row counting as
    # none. `Glucose::Aggregate#sensor_pct` averages only the days that have a
    # row, so three full days in a fortnight read as 100%, which is the answer
    # to a different question. Today is the one day left out when it has no row
    # yet: a finished day is measured against the minutes it had and today
    # against the minutes that have passed (`DayStat.minutes_elapsed`), so a row
    # for today is already fair, and the hours that have not happened must not
    # count against a period that has no row for them. The same rule serves both
    # periods; only the current one can hold today.
    def wear(rows, dates)
      rows = Array(rows)
      counted = dates.reject { |day| day == window.today && rows.none? { it.day == day } }
      return 0.0 if counted.empty?
      [ rows.sum(&:sensor_pct) / counted.length, 100.0 ].min
    end

    def thin_before?
      previous.days_with_data < T::CANT_SAY_DAYS ||
        wear(context.previous_stats, window.previous.to_a) < T::CANT_SAY_SENSOR
    end

    def reason_text
      case reason
      when :few_days
        days = aggregate.days_with_data
        t("cant_compare.few_days", count: days, n: Words.number(days))
      when :sensor_this
        t("cant_compare.sensor_this", off: (100 - wear(context.day_stats, context.dates)).round,
          period: window.period_word)
      when :nothing_before then t("cant_compare.nothing_before", cmp: comparison)
      when :sensor_before then t("cant_compare.sensor_before", cmp: comparison)
      end
    end

    def grey? = state == :cant_compare

    # ---- how it moved ---------------------------------------------------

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

    # Lows first: more time in range can never hide more lows, even when its
    # move is the bigger one. Then the biggest crossed move, by multiple of its
    # own threshold, ties to time in range; time in range falling says where
    # the lost time went. Nothing crossed says where the person stands.
    def lead_key
      return :low_up if delta(:low) >= T::TLDR_LOW

      case biggest_move
      when :tir then tir_lead
      when :low then :low_down
      else same_lead
      end
    end

    def tir_lead
      return :tir_up if delta(:tir).positive?
      delta(:high) >= delta(:low) ? :tir_down_high : :tir_down_low
    end

    # Under ten minutes of time in range is not a time to say: the sentence
    # would read "in range about 0 minutes a day".
    def same_lead = lead_minutes(:same).round < 10 ? :same_short : :same

    def biggest_move
      crossed = []
      crossed << [ :tir, delta(:tir).abs / T::TLDR_TIR ] if delta(:tir).abs >= T::TLDR_TIR
      crossed << [ :low, delta(:low).abs / T::TLDR_LOW ] if delta(:low) <= -T::TLDR_LOW
      crossed.max_by { |key, ratio| [ ratio, key == :tir ? 1 : 0 ] }&.first
    end

    # The points the sentence is about, written as time: what rose, what went
    # above or below range, or (for a quiet period) what time in range is.
    def lead_minutes(key)
      points =
        case key
        when :tir_up then delta(:tir)
        when :tir_down_high then delta(:high)
        when :tir_down_low, :low_up, :low_down then delta(:low)
        else aggregate.tir
        end
      points.abs * MINUTES_PER_POINT
    end

    # ---- the lows, from `hourly`, this period ---------------------------

    # `Context#low_part_tally` is the one definition of a low day and its part.
    def now = @now ||= context.low_part_tally(context.day_stats)

    def lows = now[:days]
    def low_part = now[:part]
    def low_count = now[:count]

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
