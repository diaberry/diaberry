require "test_helper"
require Rails.root.join("db/migrate/20260930140000_merge_trio_toggles_and_their_numbers")

# Trio draws a switch and the number it holds as one row. A sheet saved while
# the two were separate rows holds a bare switch and a bare number.
class Therapy::MergeTrioTogglesMigrationTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio")
    @sheet = Therapy::Sheet.current
    @sheet.setting("algo/smbhigh").update!(state: "own", data: true)
    @sheet.setting("algo/peak").update!(state: "default", data: false)
    @sheet.settings.find_or_create_by!(key: "algo/smbhightgt") { it.state = "own" }
          .update!(state: "own", data: 130)
    @sheet.settings.find_or_create_by!(key: "algo/peakmin") { it.state = "default" }
          .update!(state: "default", data: 75)
  end

  def migrate
    migration = MergeTrioTogglesAndTheirNumbers.new
    migration.suppress_messages { migration.up }
  end

  test "the switch's row takes the number under it" do
    migrate

    assert_equal({ "on" => true, "val" => 130 }, @sheet.setting("algo/smbhigh").data)
    assert_equal({ "on" => false, "val" => 75 }, @sheet.setting("algo/peak").data)
  end

  test "it counts as the user's own if either half was" do
    migrate

    assert_equal "own", @sheet.setting("algo/smbhigh").state
    assert_equal "default", @sheet.setting("algo/peak").state
  end

  test "the number's history is filed under the merged row and still reads as a change" do
    @sheet.update!(started_on: Date.current)
    log = lambda do |key, name, old, new|
      @sheet.entries.create!(kind: "change", setting_key: key, setting_name: name,
                             changed_on: Date.current, old_value: JSON.dump(old),
                             new_value: JSON.dump(new))
    end
    number = log.call("algo/smbhightgt", "High Glucose Target", 110, 130)
    switch = log.call("algo/smbhigh", "Enable SMB With High Glucose", false, true)

    migrate

    assert_equal "algo/smbhigh", number.reload.setting_key
    assert_equal "High Glucose Target", number.setting_name
    assert_equal [ { "on" => true, "val" => 110 }, { "on" => true, "val" => 130 } ],
                 [ number.old_data, number.new_data ]
    assert_equal [ { "on" => false, "val" => 130 }, { "on" => true, "val" => 130 } ],
                 [ switch.reload.old_data, switch.new_data ]
    assert_equal "On · 6.1 mmol/L → On · 7.2 mmol/L",
                 Therapy::Timeline.new(@sheet, units: "mmol").days.first.entries
                                  .find { it.name == "High Glucose Target" }.delta
  end

  test "running it twice changes nothing more" do
    migrate
    once = @sheet.settings.reload.map { [ it.key, it.data ] }

    migrate

    assert_equal once, @sheet.settings.reload.map { [ it.key, it.data ] }
  end
end
