# Two more lines the Therapy timeline can carry: a preset the user finished
# building and one they took away (SPEC §3.20, §8.11.5).
#
# Its own migration because in SQLite a CHECK constraint cannot be altered in
# place — Rails rebuilds the whole table to change one, copying every row. A
# timeline is a few hundred rows at most, so this is quick, but it stays alone
# in here where an operator can see it. It runs inside the default transaction,
# so a failure halfway leaves the old constraint and the old table.
class WidenTherapyChangeKinds < ActiveRecord::Migration[8.1]
  NAME = "therapy_changes_kind_is_known".freeze
  WAS = "kind IN ('change', 'written_down', 'origin', 'kept_defaults', 'app_switched')".freeze
  NOW = "kind IN ('change', 'written_down', 'origin', 'kept_defaults', 'app_switched', " \
        "'preset_added', 'preset_removed')".freeze

  def up
    remove_check_constraint :therapy_changes, WAS, name: NAME
    add_check_constraint :therapy_changes, NOW, name: NAME
  end

  # Reversible only while no row uses one of the two new kinds; a rollback on a
  # database that has them would be refused by the constraint it puts back,
  # which is the honest failure rather than a silent data loss.
  def down
    remove_check_constraint :therapy_changes, NOW, name: NAME
    add_check_constraint :therapy_changes, WAS, name: NAME
  end
end
