require "test_helper"
require Rails.root.join("db/migrate/20261002120000_align_loop_sheet_with_loop")

# A Loop sheet saved before the tree matched Loop holds the old answers: device
# names Loop never prints, a preset's target as one number, and its duration as
# one of six chips. The migration turns them into Loop's own.
class Therapy::AlignLoopSheetMigrationTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "loop")
    @sheet = Therapy::Sheet.current
    @preset = @sheet.presets.create!(kind: "preset", name: "Sleep")
    Therapy::Seed.fill_preset(@preset)
    # The old shape: no Enable Indefinitely, a single target number, a chip.
    setting("indef").destroy
    setting("tgt").update!(data: { "on" => true, "val" => 108 })
    setting("dur").update!(data: "2 h")
  end

  def setting(id) = @preset.settings.reload.find_by!("key LIKE ?", "%/#{id}")

  def migrate
    migration = AlignLoopSheetWithLoop.new
    migration.suppress_messages { migration.up }
  end

  test "a preset's single target number becomes a range of that number" do
    migrate

    assert_equal({ "on" => true, "val" => [ 108, 108 ] }, setting("tgt").data)
  end

  test "an off target keeps the number it held, as a pair" do
    setting("tgt").update!(data: { "on" => false, "val" => 100 })

    migrate

    assert_equal({ "on" => false, "val" => [ 100, 100 ] }, setting("tgt").data)
  end

  test "a duration chip becomes a length with Enable Indefinitely off" do
    migrate

    assert_equal 120, setting("dur").data
    assert_equal false, setting("indef").data
  end

  test "an indefinite duration stays indefinite and takes Loop's own hour" do
    setting("dur").update!(data: "Indefinite")

    migrate

    assert_equal true, setting("indef").data
    assert_equal 60, setting("dur").data
  end

  test "a duration typed under Other is kept, on the quarter-hour grid" do
    setting("dur").update!(data: "1 h 40 m")

    migrate

    assert_equal 105, setting("dur").data
    assert_equal false, setting("indef").data
  end

  test "the preset log is converted where it can be and left as written where it cannot" do
    key = @preset.setting_key("dur")
    chip = @sheet.entries.create!(kind: "change", setting_key: key, setting_name: "Duration",
                                  changed_on: Date.new(2026, 8, 1),
                                  old_data: "30 min", new_data: "Indefinite")
    target = @sheet.entries.create!(kind: "change", setting_key: @preset.setting_key("tgt"),
                                    setting_name: "Target Range", changed_on: Date.new(2026, 8, 2),
                                    old_data: { "on" => false, "val" => 108 },
                                    new_data: { "on" => true, "val" => 112 })

    migrate

    assert_equal 30, chip.reload.old_data
    assert_equal "Indefinite", chip.new_data, "a word that is not a length reads as it was written"
    assert_equal({ "on" => false, "val" => [ 108, 108 ] }, target.reload.old_data)
    assert_equal({ "on" => true, "val" => [ 112, 112 ] }, target.new_data)
  end

  test "devices take the names Loop prints, and what has no single answer is left" do
    { "devices/pump" => "Omnipod Eros", "devices/cgm" => "Dexcom G6 / ONE / G5",
      "devices/insulintype" => "Humalog" }.each do |key, value|
      @sheet.setting(key).update!(data: value, state: "own")
    end

    migrate

    assert_equal "Omnipod Classic", @sheet.setting("devices/pump").data
    assert_equal "Dexcom G6", @sheet.setting("devices/cgm").data
    assert_equal "Humalog (insulin lispro)", @sheet.setting("devices/insulintype").data

    @sheet.setting("devices/pump").update!(data: "Medtronic 515/715")
    migrate
    assert_equal "Medtronic 515/715", @sheet.setting("devices/pump").data
  end

  test "a device left blank stays blank" do
    migrate

    assert @sheet.setting("devices/pump").blank?
  end

  test "a device's log reads in the new names too" do
    entry = @sheet.entries.create!(kind: "change", setting_key: "devices/insulintype",
                                   setting_name: "Insulin type", changed_on: Date.new(2026, 8, 1),
                                   old_data: "Novolog", new_data: "Fiasp")

    migrate

    assert_equal "Novolog (insulin aspart)", entry.reload.old_data
    assert_equal "Fiasp", entry.new_data
  end

  test "nothing is done for an install that never chose Loop" do
    Therapy::Sheet.where(aid_app: "loop").destroy_all

    assert_nothing_raised { migrate }
  end
end
