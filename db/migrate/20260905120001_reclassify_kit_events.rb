class ReclassifyKitEvents < ActiveRecord::Migration[8.1]
  # Every site change and sensor start the diary already holds is filed as
  # `kind: "other"` with the whole document in `raw`, because until the
  # migration before this there was no kind for them. One pass, idempotent, and
  # `bin/rails diaberry:reclassify_kit_events` repeats it if this dies halfway
  # (SPEC §5.6).
  #
  # `day_stats` need no recompute: nothing in them reads these kinds.
  def up
    changed = Diaberry::ReclassifyAdjustments.run!(kinds: Treatment::KIT_KINDS)
    say "reclassified #{changed} treatments as kit events"
  end

  # The rows are still exactly the documents they arrived as; putting them all
  # back to `other` would lose nothing and gain nothing, so it does not.
  def down
    say "the documents are unchanged; nothing to undo"
  end
end
