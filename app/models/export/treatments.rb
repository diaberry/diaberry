module Export
  # treatments.csv: every treatment row of any kind, the complete log. The
  # other two treatment files are slices of this one (SPEC §8.8). Targets are
  # the only glucose in it, in the reader's unit, with `unit` saying which.
  class Treatments < Sheet
    NAME = "treatments.csv".freeze
    COLUMNS = %w[ date time kind label insulin carbs rate duration_min automatic
                  percentage target_low target_high unit timeshift_min indefinite
                  timezone utc ].freeze
    CURSOR = [ :day, :occurred_at, :id ].freeze

    private

    def records = Treatment.all

    def cells(row)
      date, time, timezone, utc = @moment.at(row.occurred_at)
      [ date, time, row.kind, label(row), row.insulin, row.carbs, row.rate,
        row.duration_min, row.automatic, row.percentage,
        glucose(row.target_low), glucose(row.target_high), unit_label,
        row.timeshift_min, row.indefinite, timezone, utc ]
    end
  end
end
