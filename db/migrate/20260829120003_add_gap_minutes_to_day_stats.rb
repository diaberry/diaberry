class AddGapMinutesToDayStats < ActiveRecord::Migration[8.1]
  def change
    # How much of the day the sensor was not reporting, in minutes. Derived
    # from readings_count against expected_count, but stored, because the
    # diary draws it on every cell of a 92-day window and must never go near
    # the readings table to do it (SPEC §3.7, §11.2).
    #
    # Existing rows start at 0 and are corrected by their next recompute; a
    # missing slice on an old day is a smaller wrong than a slow diary.
    add_column :day_stats, :gap_minutes, :integer, null: false, default: 0
  end
end
