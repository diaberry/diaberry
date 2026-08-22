module Appointments
  # The numbers an archived visit freezes (SPEC §8.5). Once written they never
  # change, which is the whole point: next year you can see what you actually
  # brought to the clinic.
  class Snapshot
    def initialize(window, user: Current.user, aggregate: nil)
      @window = window
      @user = user
      @aggregate = aggregate
    end

    def period_label = @window.label

    def rows
      @rows ||= [
        { "label" => "Time in range", "value" => percent(aggregate.tir) },
        { "label" => "Average glucose", "value" => average },
        { "label" => "Insulin a day", "value" => format("%.1f U", aggregate.insulin_per_day) },
        { "label" => "Variability", "value" => percent(aggregate.cv) },
        { "label" => "Sensor wear", "value" => percent(aggregate.sensor_pct) }
      ]
    end

    def any? = aggregate.any?

    private

    # A caller that already computed the window's aggregate (the desk shares
    # one with its rail) hands it in through the constructor.
    def aggregate = @aggregate ||= Glucose::Aggregate.for_window(@window)

    def percent(value) = value.nil? ? "—" : "#{value.round}%"

    def average
      Glucose::Units.format(aggregate.average_mgdl, units: @user.units, with_unit: true)
    end
  end
end
