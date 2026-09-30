module Export
  # carbs.csv: one carb entry a row, from every treatment that carries grams,
  # `carbs` rows and `bolus` rows alike: a Meal Bolus is one row holding both
  # units and grams (SPEC §5.6). That is the Diary's own rule, which sums
  # `carbs` over all of a day's treatments (`DayStat.recompute`), so the two
  # totals agree by construction and a test holds them to it.
  #
  # No `label`: a carb entry carries no name of its own, so the label Diaberry
  # keeps is the app's event type ("Carb Correction" on every row from Trio),
  # and `kind` already says whether the grams came with a bolus. The names people
  # see in a demo ("Breakfast") are not in real data. treatments.csv keeps it.
  class Carbs < Sheet
    NAME = "carbs.csv".freeze
    COLUMNS = %w[ date time grams kind timezone utc ].freeze
    CURSOR = [ :day, :occurred_at, :id ].freeze

    private

    def records = Treatment.where("carbs > 0")

    def cells(row)
      date, time, timezone, utc = @moment.at(row.occurred_at)
      [ date, time, row.carbs, row.kind, timezone, utc ]
    end
  end
end
