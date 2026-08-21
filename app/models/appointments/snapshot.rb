module Appointments
  # The numbers an archived visit freezes (PLAN §8.5). Once written they never
  # change, which is the whole point: next year you can see what you actually
  # brought to the clinic.
  class Snapshot
    def initialize(window, user: Current.user)
      @window = window
      @user = user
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

    def aggregate = @aggregate ||= Glucose::Aggregate.for_window(@window)

    def percent(value) = value.nil? ? "—" : "#{value.round}%"

    def average
      Glucose::Units.format(aggregate.average_mgdl, units: @user.units, with_unit: true)
    end
  end
end
