require "test_helper"
require Rails.root.join("db/migrate/20261221120200_fill_therapy_group_names")

# A timeline line about a preset's row used to say only the row's name. The
# migration puts the preset's name on the lines already written, where the
# preset still exists.
class Therapy::FillGroupNamesMigrationTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio")
    @sheet = Therapy::Sheet.current
    @sleep = @sheet.presets.create!(kind: "adjustment", name: "Sleep")
    @walk = @sheet.presets.create!(kind: "temp_target", name: "Walk")
  end

  def line(key, name, **attributes)
    @sheet.entries.create!(kind: "change", setting_key: key, setting_name: name,
                           changed_on: Date.new(2026, 12, 1), old_value: "1", new_value: "2",
                           **attributes)
  end

  def migrate
    migration = FillTherapyGroupNames.new
    migration.suppress_messages { migration.up }
  end

  test "a line about a preset's row gets the preset's caption" do
    sleep_line = line("preset:#{@sleep.id}/dur", "Duration")
    walk_line = line("preset:#{@walk.id}/tgt", "Target Glucose")

    migrate

    assert_equal "Override · Sleep", sleep_line.reload.group_name
    assert_equal "Temp Target · Walk", walk_line.reload.group_name
  end

  test "a line about the app's own setting, or one that already has a name, is left alone" do
    global = line("algo/asmax", "Autosens Max")
    named = line("preset:#{@sleep.id}/dur", "Duration", group_name: "Override · Sleep, as it was")

    migrate

    assert_nil global.reload.group_name
    assert_equal "Override · Sleep, as it was", named.reload.group_name
  end

  test "a line about a preset that has since been removed stays as it was" do
    gone = line("preset:#{@walk.id}/tgt", "Target Glucose")
    @walk.destroy!

    assert_nothing_raised { migrate }

    assert_nil gone.reload.group_name
    assert_equal "Target Glucose", gone.setting_name
  end
end
