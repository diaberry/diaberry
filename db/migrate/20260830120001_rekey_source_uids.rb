class RekeySourceUids < ActiveRecord::Migration[8.1]
  # Rows imported before the identity rules were settled are keyed on
  # Nightscout's own `_id`, which the write door would never produce - so the
  # same reading would land twice during a mode switch. One pass, idempotent,
  # and `bin/rails diaberry:rekey` repeats it if this dies halfway (SPEC §5.6).
  def up
    counts = Diaberry::Rekey.run!
    say "rekeyed #{counts[:readings]} readings and #{counts[:treatments]} treatments"
  end

  # The old keys were Nightscout's to mint and are not recoverable.
  def down
    say "source_uid keys are not restorable; nothing to undo"
  end
end
