class AddSetupToTherapyPresetsAndGroupToTherapyChanges < ActiveRecord::Migration[8.1]
  # A preset is "being set up" from the moment it is added until the user says
  # it is done, and while it is, filling in its rows is not a change to
  # anything: it has never run (SPEC §8.11.5). `false` is right for every
  # preset that already exists, and for one added before tracking started.
  #
  # And a timeline line about a preset's row has to say which preset. The name
  # is kept on the line itself, as `setting_name` is, so a preset that is later
  # removed or renamed still reads as what it was when the line was written.
  # Not backfilled here: `FillTherapyGroupNames` does that, once.
  def change
    add_column :therapy_presets, :draft, :boolean, null: false, default: false
    add_column :therapy_changes, :group_name, :text
  end
end
