module Export
  # readings.csv: one glucose reading a row. The first five columns are the
  # file the CSV download always was, in the same order, so a sheet built on
  # them keeps working; `utc` goes after them (SPEC §8.8, D16).
  class Readings < Sheet
    NAME = "readings.csv".freeze
    COLUMNS = %w[ date time glucose unit timezone utc ].freeze
    CURSOR = [ :day, :measured_at, :id ].freeze

    private

    def records = GlucoseReading.all

    def cells(reading)
      date, time, timezone, utc = @moment.at(reading.measured_at)
      [ date, time, Glucose::Units.format(reading.value_mgdl, units: @units), unit_label, timezone, utc ]
    end
  end
end
