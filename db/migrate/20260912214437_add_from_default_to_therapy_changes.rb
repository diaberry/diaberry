# Whether the value this entry moved off was the app's own shipped default —
# something Diaberry filled in and nobody ever confirmed — rather than a number
# the user wrote down (SPEC §3.20, §8.11.4).
#
# The timeline says so: "Trio's 1.2 → 1.4" rather than "1.2 → 1.4", which
# states the old number as a fact about the user's therapy when it was never
# more than our guess.
#
# **Nullable, and not backfilled.** An entry written before this shipped does
# not know, and a row's state at the time cannot be recovered from anything
# that was stored — so those entries say nothing rather than guess.
class AddFromDefaultToTherapyChanges < ActiveRecord::Migration[8.1]
  def change
    add_column :therapy_changes, :from_default, :boolean
  end
end
