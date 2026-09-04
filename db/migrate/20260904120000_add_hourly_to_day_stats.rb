# The day vector: 24 entries, one per local hour, each holding the readings
# that fell in it as `[count, mean_mgdl, sd_mgdl, n_below, n_above]`
# (SPEC §3.7). An experiment watches one part of the day across up to 90 days
# before a change and 90 after — 180 days of readings, which the ≤ 92-day
# raw-read rule forbids (SPEC §11.2). Time in range over a set of hours is
# exact from the counts, and the pooled mean and SD from the per-hour ones,
# so the column answers the question the readings table is not allowed to.
#
# Nullable, and nil until the row is recomputed: `ALTER TABLE ADD COLUMN` in
# SQLite is a metadata write, so this is instant on five years of data and
# `bin/rails diaberry:recompute_all` fills it in afterwards. About 500 bytes
# a day, ~1 MB at five years.
class AddHourlyToDayStats < ActiveRecord::Migration[8.1]
  def change
    add_column :day_stats, :hourly, :json
  end
end
