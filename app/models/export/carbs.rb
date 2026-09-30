module Export
  # carbs.csv: one carb entry a row, from every treatment that carries grams,
  # `carbs` rows and `bolus` rows alike: a Meal Bolus is one row holding both
  # units and grams (SPEC §5.6). That is the Diary's own rule, which sums
  # `carbs` over all of a day's treatments (`DayStat.recompute`), so the two
  # totals agree by construction and a test holds them to it.
  class Carbs < Sheet
    NAME = "carbs.csv".freeze
    COLUMNS = %w[ date time grams kind label timezone utc ].freeze
    CURSOR = [ :day, :occurred_at, :id ].freeze

    private

    def records = Treatment.where("carbs > 0")

    def cells(row)
      date, time, timezone, utc = @moment.at(row.occurred_at)
      [ date, time, row.carbs, row.kind, label(row), timezone, utc ]
    end
  end
end
