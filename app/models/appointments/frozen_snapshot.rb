module Appointments
  # The read side of a filed visit's numbers, and the only thing that knows the
  # stored shape. Two shapes exist and both have to render:
  #
  #   v2 — a Hash written by `Appointments::Snapshot`: the range distribution,
  #        the basal/bolus split, and per-metric units and tones.
  #   v1 — an Array of {label, value} strings written before Appointments 2.0.
  #
  # A v1 record cannot be backfilled: you cannot reconstruct a frozen window's
  # distribution after the fact, which is the point of freezing it. So it
  # degrades rather than inventing anything — no range card, no split, no
  # colour coding, and every metric it does hold is rendered, because in old
  # data an absent metric and a zero are indistinguishable and dropping the
  # zeros would delete legitimate ones (SPEC §3.10).
  class FrozenSnapshot
    Card = Struct.new(:key, :label, :value, :unit, :tone, keyword_init: true)

    def initialize(appointment, today: nil)
      @appointment = appointment
      @today = today || Current.today
      @data = appointment.stats_snapshot
    end

    def legacy? = !@data.is_a?(Hash)

    def any? = cards.any? || tir?

    # ── the period pill ──────────────────────────────────────────────────────
    # Real dates where we have them. A v1 record only has the span label it was
    # filed with, and that is the one place the relative wording is honest:
    # it is genuinely all that visit recorded.
    def period
      return @appointment.period_label if window.nil?
      window.span_label
    end

    # ── time in range ────────────────────────────────────────────────────────
    def tir? = tir_data.present?
    def tir_target = tir_data&.dig("target")

    def tir_stack
      Array(tir_data&.dig("stack")).map { [ it["pct"], Glucose::Buckets.fill(it["key"]) ] }
    end

    # What the archive row shows. v1 kept time in range as an ordinary row.
    def tir_label
      return "#{tir_target}% in range" if tir?
      legacy_tir = Array(@data).find { it["label"] == "Time in range" }
      legacy_tir ? "#{legacy_tir["value"]} in range" : nil
    end

    # ── insulin ──────────────────────────────────────────────────────────────
    # The wide card with the split bar takes the place the carbs card would
    # have had. Someone who does not count carbs gets the split; someone who
    # does gets a compact total beside their carbs (SPEC §8.5, §4.8).
    def wide_insulin? = insulin_data.present? && !carbs?

    def carbs? = rows.any? { it["key"] == "carbs" }

    def insulin_total = format_units(insulin_data&.dig("total"))
    def basal_units   = format_units(insulin_data&.dig("basal"))
    def bolus_units   = format_units(insulin_data&.dig("bolus"))
    def basal_flex    = insulin_data&.dig("basal").to_f
    def bolus_flex    = insulin_data&.dig("bolus").to_f

    # ── the card grid ────────────────────────────────────────────────────────
    def cards
      @cards ||= if legacy?
        Array(@data).map do |row|
          Card.new(key: nil, label: row["label"], value: row["value"], unit: nil, tone: "plain")
        end
      else
        rows.reject { wide_insulin? && it["key"] == "insulin" }
            .map { Card.new(key: it["key"], label: it["label"], value: it["value"], unit: it["unit"], tone: it["tone"]) }
      end
    end

    # Derived from how many cards there are, so a lone card never sits beside
    # empty space: 6 → 3 across, 5 → 3 with the last spanning two, 4 → 2×2,
    # 1 → full width. CSS collapses this to 2 under 860px and 1 under 560px.
    def grid_columns
      count = cards.length
      return 1 if count <= 1
      (count % 3).zero? || count == 5 ? 3 : 2
    end

    # The odd card out stretches to close the row rather than leaving a hole.
    def span_last? = grid_columns == 3 && (cards.length % 3) == 2

    private

    def tir_data = legacy? ? nil : @data["tir"]
    def insulin_data = legacy? ? nil : @data["insulin"]
    def rows = legacy? ? [] : Array(@data["rows"])

    def format_units(value) = value.nil? ? nil : format("%.1f", value)

    # Rebuilding the window is how the pill gets "6 – 19 Aug" without a second
    # date formatter: `Window#span_label` already writes exactly that, and adds
    # the year once the record is old enough to need it.
    def window
      return @window if defined?(@window)
      start_date = @appointment.window_start
      end_date = @appointment.window_end
      @window = if start_date && end_date
        Window.new(start_date: start_date, days: (end_date - start_date).to_i + 1, today: @today)
      end
    end
  end
end
