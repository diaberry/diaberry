module Export
  # insulin.csv: what was delivered, as events. A dose is `units`; a temp basal
  # is a `rate_u_per_h` for `duration_min`. Not daily totals: those are derived
  # from the schedule plus the temp basals and live in the Diary (SPEC §5.7).
  #
  # `units` is blank on a temp basal and `rate_u_per_h` on a dose, so summing
  # `units` is the bolus total and nothing else. `profile_basal` is a kind
  # nothing writes (SPEC §3.5), so it is not here; treatments.csv lists it.
  #
  # No `label`: from a loop it is the event type ("Correction Bolus", "Temp
  # Basal"), which `type` already says, and the complete log keeps it.
  class Insulin < Sheet
    NAME = "insulin.csv".freeze
    COLUMNS = %w[ date time type units rate_u_per_h duration_min automatic
                  timezone utc ].freeze
    CURSOR = [ :day, :occurred_at, :id ].freeze

    private

    def records
      Treatment.where(kind: Treatment::BOLUS_KINDS).where("insulin > 0")
               .or(Treatment.temp_basals)
    end

    def cells(row)
      date, time, timezone, utc = @moment.at(row.occurred_at)
      dose = row.bolus?
      [ date, time, row.kind, (row.insulin if dose), (row.rate unless dose),
        row.duration_min, row.automatic, timezone, utc ]
    end
  end
end
