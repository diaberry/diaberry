# The five columns behind the adjustments lane (SPEC §3.5, §8.3.5). Trio, Loop
# and AndroidAPS all upload a temp target, an override and a profile switch as
# ordinary treatments, and today the whole document lands in `raw` under
# `kind: "other"` — read by nothing. These are the fields the lane and its
# hover card need, so that reading a day does not mean parsing JSON.
#
# `ALTER TABLE ADD COLUMN` in SQLite is a metadata write and does not touch a
# row, so this one is instant on five years of data. The CHECK constraint that
# admits the three new kinds rebuilds the table and is the migration after this.
class AddAdjustmentFieldsToTreatments < ActiveRecord::Migration[8.1]
  def change
    change_table :treatments, bulk: true do |t|
      # Insulin needs as a percentage of usual: Loop's `insulinNeedsScaleFactor`
      # scaled up, AndroidAPS's `percentage` as sent. 100 means unchanged.
      t.float :percentage
      # mg/dL, the canonical unit (SPEC §4.1). Equal to each other on a single
      # target; a real low–high pair on Loop's `correctionRange`.
      t.float :target_low
      t.float :target_high
      # AndroidAPS only, and the only app with the idea: a profile switch can
      # shift the whole schedule in time. Sent in milliseconds, stored in
      # minutes so it reads like `duration_min` beside it.
      t.float :timeshift_min
      # No end time was ever set, which is different from a duration of zero.
      # `duration_min` is nil on these rows.
      t.boolean :indefinite, null: false, default: false
    end
  end
end
