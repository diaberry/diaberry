require "test_helper"
require Rails.root.join("db/migrate/20261002200000_align_androidaps_sheet_with_androidaps")

# An AndroidAPS sheet saved before the tree matched AndroidAPS files its rows
# under screens that are not the phone's, spells devices the way nobody's phone
# does and keeps the three temp targets as presets. The migration moves them.
class Therapy::AlignAndroidapsSheetMigrationTest < ActiveSupport::TestCase
  OLD_ROWS = { "devices/simple" => false, "devices/pump" => "Omnipod DASH",
               "devices/cgm" => "Dexcom (BYODA)", "devices/insulintype" => "Fiasp",
               "loop/apsmode" => "Closed", "loop/ptype" => "teen", "loop/maxbolus" => 7,
               "loop/maxcarbs" => 40, "loop/lgs" => 70, "algo/ci5" => 9, "algo/asmax" => 1.4,
               "algo/asmin" => 0.8, "algo/asper" => 12 }.freeze

  setup do
    Current.user = create_user(aid_app: "androidaps")
    @sheet = Therapy::Sheet.current
    # The old shape: the rows are where the old tree filed them, the user's own,
    # and the temp targets are not rows yet.
    @sheet.settings.where("key LIKE 'adjust/%'").delete_all
    OLD_ROWS.each do |key, value|
      @sheet.settings.where(key: AlignAndroidapsSheetWithAndroidaps::MOVES.fetch(key, key)).delete_all
      setting = @sheet.settings.new(key: key, state: "own", changed_on: Date.new(2026, 8, 1))
      setting.data = value
      setting.save!
    end
  end

  def migrate
    migration = AlignAndroidapsSheetWithAndroidaps.new
    migration.suppress_messages { migration.up }
  end

  def data(key) = @sheet.setting(key).data

  def preset(name, tgt:, dur:)
    @sheet.presets.create!(kind: "temp_target", name: name).tap do |preset|
      { "tgt" => tgt, "dur" => dur }.each do |id, value|
        setting = @sheet.settings.create!(therapy_preset_id: preset.id, key: preset.setting_key(id),
                                          state: "own", changed_on: Date.new(2026, 8, 2))
        setting.data = value
        setting.save!
      end
    end
  end

  test "a row that moved to another screen keeps its value and its state" do
    migrate

    assert_equal false, data("general/simple")
    assert_equal [ 7, 40 ], [ data("safety/maxbolus"), data("safety/maxcarbs") ]
    assert_equal 70, data("algo/lgs")
    assert_equal [ 9, 1.4, 0.8, 12 ],
                 %w[absorb/ci5 absorb/asmax absorb/asmin absorb/asper].map { data(it) }
    assert @sheet.setting("safety/maxbolus").own?
    assert_equal Date.new(2026, 8, 1), @sheet.setting("safety/maxbolus").changed_on
    assert_nil @sheet.setting("loop/maxbolus"), "it is filed in one place only"
  end

  test "the log goes with the row" do
    entry = @sheet.entries.create!(kind: "change", setting_key: "algo/asmax",
                                   setting_name: "Autosens Max", changed_on: Date.new(2026, 8, 3),
                                   old_value: JSON.dump(1.2), new_value: JSON.dump(1.4))

    migrate

    assert_equal "absorb/asmax", entry.reload.setting_key
    assert_equal [ 1.2, 1.4 ], [ entry.old_data, entry.new_data ]
  end

  test "a row the sheet had already filled in under the new key gives way to the user's own" do
    @sheet.settings.where(key: "safety/maxbolus").delete_all
    Therapy::Seed.fill(@sheet)
    assert @sheet.setting("safety/maxbolus").blank?

    migrate

    assert_equal 7, data("safety/maxbolus")
  end

  test "devices take the names Config Builder prints" do
    migrate

    assert_equal "Dash", data("devices/pump")
    assert_equal "BYODA", data("devices/cgm")
  end

  test "both Dana pumps are one entry, and a name with no single answer is left as written" do
    @sheet.setting("devices/pump").update!(data: "Dana RS")
    @sheet.setting("devices/cgm").update!(data: "Libre via patched app")

    migrate

    assert_equal "Dana-i/RS", data("devices/pump")
    assert_equal "Libre via patched app", data("devices/cgm")
  end

  test "patient type becomes the word the phone shows" do
    migrate
    assert_equal "Teenage", data("safety/ptype")

    @sheet.setting("safety/ptype").update!(data: "adult")
    migrate
    assert_equal "Adult", data("safety/ptype")
  end

  test "device names in the log are renamed too" do
    entry = @sheet.entries.create!(kind: "change", setting_key: "devices/pump",
                                   setting_name: "Pump", changed_on: Date.new(2026, 8, 3),
                                   old_value: JSON.dump("Omnipod Eros"),
                                   new_value: JSON.dump("Omnipod DASH"))

    migrate

    assert_equal [ "Omnipod", "Dash" ], [ entry.reload.old_data, entry.new_data ]
  end

  test "a preset called Hypo becomes the Hypo rows, history included" do
    hypo = preset("Hypo", tgt: 150, dur: 45)
    entry = @sheet.entries.create!(kind: "change", setting_key: hypo.setting_key("tgt"),
                                   setting_name: "Target", changed_on: Date.new(2026, 8, 3),
                                   old_value: JSON.dump(160), new_value: JSON.dump(150))

    migrate

    assert_equal [ 150, 45 ], [ data("adjust/hypo_tgt"), data("adjust/hypo_dur") ]
    assert @sheet.setting("adjust/hypo_tgt").own?
    assert_equal Date.new(2026, 8, 2), @sheet.setting("adjust/hypo_tgt").changed_on
    assert_equal "adjust/hypo_tgt", entry.reload.setting_key
    assert_not Therapy::Preset.exists?(hypo.id)
  end

  test "the names are matched without regard to case or spacing" do
    preset(" eating soon ", tgt: 95, dur: 30)

    migrate

    assert_equal [ 95, 30 ], [ data("adjust/eatingsoon_tgt"), data("adjust/eatingsoon_dur") ]
  end

  test "a slot nobody had a preset for keeps the number the phone ships" do
    migrate

    assert_equal [ 140, 90 ], [ data("adjust/activity_tgt"), data("adjust/activity_dur") ]
    assert @sheet.setting("adjust/activity_tgt").on_default?
  end

  test "a temp target of the user's own has no slot, and is left unread rather than lost" do
    walk = preset("Walk", tgt: 130, dur: 60)

    migrate

    assert Therapy::Preset.exists?(walk.id)
    assert_equal 130, @sheet.setting(walk.setting_key("tgt")).data
  end

  test "a second preset of the same name is not a second slot" do
    preset("Hypo", tgt: 150, dur: 45)
    again = preset("Hypo", tgt: 170, dur: 20)

    migrate

    assert_equal 150, data("adjust/hypo_tgt")
    assert Therapy::Preset.exists?(again.id)
  end

  test "the rows the tree no longer has are left in the database, unread" do
    migrate

    assert_equal "Fiasp", data("devices/insulintype")
    assert_nil Therapy::Tree.for("androidaps").row("devices/insulintype")
    assert_nil Therapy::Tree.for("androidaps").row("loop/apsmode")
  end

  test "running it twice changes nothing more" do
    preset("Hypo", tgt: 150, dur: 45)
    migrate
    once = @sheet.settings.reload.order(:key).map { [ it.key, it.data, it.state ] }

    migrate

    assert_equal once, @sheet.settings.reload.order(:key).map { [ it.key, it.data, it.state ] }
  end

  test "there is nothing to do without an AndroidAPS sheet" do
    @sheet.destroy!

    assert_nothing_raised { migrate }
  end
end
