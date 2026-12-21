class FillTherapyGroupNames < ActiveRecord::Migration[8.1]
  # A timeline line about one row of an override, temp target or preset used to
  # carry only the row's name — "Duration 1 h → 7 h" — and not which preset it
  # was about. From now on the line keeps the preset's caption (`group_name`),
  # and the timeline says it above the name.
  #
  # The lines already written get it here, where the preset still exists: the
  # setting key holds the preset's id, so it can be found. A line about a preset
  # that has since been removed has nothing left to ask, and stays as it was.
  # Lines that already carry one, and lines about the app's own settings, are
  # left alone.
  def up
    filled = 0
    Therapy::Change.where(group_name: nil).where("setting_key LIKE 'preset:%/%'").find_each do |change|
      preset = Therapy::Preset.find_by(id: change.setting_key[/\Apreset:(\d+)\//, 1])
      tree = preset&.sheet&.tree
      next if tree.nil?

      change.update!(group_name: preset.caption(tree))
      filled += 1
    end

    say "named the preset on #{filled} timeline lines"
  end

  # Nothing to undo: a line that names its preset is simply a fuller line.
  def down
    say "nothing to undo: the name stays on the line"
  end
end
