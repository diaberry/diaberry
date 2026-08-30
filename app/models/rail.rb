# The shared right rail (SPEC §8.6). Diary passes a window, the daily view
# passes one day, Patterns passes a filtered window plus delta chips.
class Rail
  attr_reader :aggregate, :units

  # The labels say what the number is, not what it is per. "Insulin a day" over
  # a fortnight is an average and reads like a total; "Average insulin" is what
  # it has always been (SPEC §8.6). One day has no average, so the daily view
  # passes the bare noun.
  def initialize(aggregate, units:, insulin_label: "Average insulin",
                 carbs_label: "Average carbs", previous: nil, low: nil, high: nil)
    @aggregate = aggregate
    @units = units
    @insulin_label = insulin_label
    @carbs_label = carbs_label
    @previous = previous
    @low = low
    @high = high
  end

  def tir = aggregate.tir.round
  def tir_stack = Glucose::Buckets::KEYS.map { [ aggregate.pct(it), Glucose::Buckets.fill(it) ] }

  def tir_rows
    Glucose::Buckets::KEYS.reverse.map do |key|
      {
        key: key,
        range: Glucose::Buckets.range_label(key, low: @low, high: @high, units: units),
        percent: aggregate.pct(key).round,
        fill: Glucose::Buckets.fill(key),
        text: Glucose::Buckets.text(key)
      }
    end
  end

  def range_footer = "#{Glucose::Units.label(units)} · target #{Glucose::Units.range_label(@low, @high, units: units)}"

  def average = Glucose::Units.format(aggregate.average_mgdl, units: units)

  def insulin_label = @insulin_label

  def carbs_label = @carbs_label
  def insulin_total = format("%.1f", aggregate.insulin_per_day)
  def basal_units = format("%.1f", aggregate.basal_per_day)
  def bolus_units = format("%.1f", aggregate.bolus_per_day)
  def basal_flex = aggregate.basal_per_day
  def bolus_flex = aggregate.bolus_per_day

  # Grams a day, rounded: a carb count is not a measurement to a decimal place
  # (SPEC §8.6). Whether the tile is shown at all is the user's preference,
  # which the view asks about — the rail only knows the number.
  def carbs_per_day = aggregate.carbs_per_day.round

  def automated? = aggregate.automated?
  def auto_pct = aggregate.auto_pct&.round

  def cv = aggregate.cv&.round
  def cv_good? = aggregate.cv_met?

  def sensor = aggregate.sensor_pct.round
  def sensor_partial? = aggregate.sensor_partial?
  def sensor_note = "These numbers cover only part of the period."

  def any? = aggregate.any?

  # Delta chips are a Patterns-only affordance (SPEC §8.6).
  def chips? = @previous.present? && @previous.any?

  def chip(key)
    return nil unless chips?
    Chip.for(key, aggregate: aggregate, previous: @previous, units: units)
  end
end
