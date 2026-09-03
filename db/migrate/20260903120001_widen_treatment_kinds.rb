# Three more kinds a treatment can be: the temp target, the override and the
# profile switch the adjustments lane draws (SPEC §3.5, §5.6).
#
# Its own migration because in SQLite a CHECK constraint cannot be altered in
# place — Rails rebuilds the whole table to change one, copying every row. On
# five years of treatments that is the one slow step in this release, so it is
# alone in here where an operator can see it, and `UPGRADING.md` says to take
# the usual backup first. It runs inside the default transaction, so a failure
# halfway leaves the old constraint and the old table.
class WidenTreatmentKinds < ActiveRecord::Migration[8.1]
  NAME = "treatments_kind_is_known".freeze
  WAS = "kind IN ('bolus', 'smb', 'carbs', 'temp_basal', 'profile_basal', 'note', 'other')".freeze
  NOW = "kind IN ('bolus', 'smb', 'carbs', 'temp_basal', 'profile_basal', 'note', " \
        "'temp_target', 'override', 'profile_switch', 'other')".freeze

  def up
    remove_check_constraint :treatments, WAS, name: NAME
    add_check_constraint :treatments, NOW, name: NAME
  end

  # Reversible only while no row uses one of the three new kinds; a rollback on
  # a database that has them would be refused by the constraint it puts back,
  # which is the honest failure rather than a silent data loss.
  def down
    remove_check_constraint :treatments, NOW, name: NAME
    add_check_constraint :treatments, WAS, name: NAME
  end
end
