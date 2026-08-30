module Appointments
  # The numbers a filed visit freezes (SPEC §8.5). Once written they never
  # change, which is the whole point: next year you can see what you actually
  # brought to the clinic.
  #
  # This is the write side. `Appointments::FrozenSnapshot` reads what it wrote,
  # and is the only thing that knows the stored shape.
  #
  # Values are frozen as formatted strings, so a visit keeps the unit it was
  # taken in even if the user switches mmol/L and mg/dL afterwards. That is the
  # right answer for a record of what you brought to a room.
  class Snapshot
    VERSION = 2

    def initialize(window, user: Current.user, aggregate: nil)
      @window = window
      @user = user
      @aggregate = aggregate
    end

    def period_label = @window.label
    def window_start = @window.start_date
    def window_end   = @window.end_date

    def data
      {
        "version" => VERSION,
        "tir" => tir,
        "insulin" => insulin,
        "rows" => rows
      }.compact
    end

    def any? = aggregate.any?

    private

    # A caller that already computed the window's aggregate (the desk shares
    # one with its rail) hands it in through the constructor.
    def aggregate = @aggregate ||= Glucose::Aggregate.for_window(@window)

    # Bucket keys and percentages only — the fill colours are presentation and
    # are asked of `Glucose::Buckets` at render time, so a palette change does
    # not have to reach back into filed records.
    def tir
      return nil unless any?
      {
        "target" => aggregate.tir.round,
        "stack" => Glucose::Buckets::KEYS.map { { "key" => it.to_s, "pct" => aggregate.pct(it) } }
      }
    end

    def insulin
      return nil unless any? || aggregate.insulin_per_day.positive?
      {
        "total" => aggregate.insulin_per_day,
        "basal" => aggregate.basal_per_day,
        "bolus" => aggregate.bolus_per_day
      }
    end

    # A metric with no data behind it is left out rather than frozen as a zero:
    # "0 g" in carb orange reads as a bad result invented out of nothing
    # (SPEC §3.10). The same rule the rail already applies to
    # time in automated (SPEC §4.7).
    def rows
      [ average_row, insulin_row, carbs_row, automated_row, variability_row, sensor_row ].compact
    end

    def average_row
      return nil unless any?
      row("average", "Average glucose", Glucose::Units.format(aggregate.average_mgdl, units: @user.units),
          Glucose::Units.label(@user.units), "green")
    end

    def insulin_row
      return nil if insulin.nil?
      row("insulin", "Average insulin", format("%.1f", aggregate.insulin_per_day), "U", "plain")
    end

    # Whether carbs are counted at all is the user's preference, derived or
    # pinned (SPEC §4.8) — not a question about whether this window happens to
    # hold any grams. Someone who counts carbs and ate none logged a real zero.
    def carbs_row
      return nil unless @user.counts_carbs?
      row("carbs", "Average carbs", aggregate.carbs_per_day.round.to_s, "g", "carb")
    end

    def automated_row
      return nil unless aggregate.automated?
      row("automated", "Time in automated", aggregate.auto_pct.round.to_s, "%", "blue")
    end

    def variability_row
      cv = aggregate.cv
      return nil if cv.nil?
      row("variability", "Variability", cv.round.to_s, "%", aggregate.cv_met? ? "green" : "warn")
    end

    def sensor_row
      return nil unless any?
      row("sensor", "Sensor wear", aggregate.sensor_pct.round.to_s, "%", "plain")
    end

    def row(key, label, value, unit, tone)
      { "key" => key, "label" => label, "value" => value, "unit" => unit, "tone" => tone }
    end
  end
end
