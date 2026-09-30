require "test_helper"
require Rails.root.join("db/migrate/20260930130000_rebuild_trio_adjustments")

# A preset saved under the first draft of Trio's Adjustment form holds yes-or-no
# answers and a duration chip. The migration turns them into Trio's own.
class Therapy::RebuildTrioAdjustmentsMigrationTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio")
    @sheet = Therapy::Sheet.current
    @preset = @sheet.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(@preset)
    # The old shape: only its six rows, holding the old kinds of value.
    @preset.settings.select { it.key.end_with?(*%w[/smbfrom /smbto /smbadv /uammin /indef]) }
           .each(&:destroy)
    old = { "isfcr" => false, "smb" => true, "dur" => "2 h", "smbmin" => 45, "pct" => 80 }
    old.each { |id, value| setting(id).update!(data: value) }
  end

  def setting(id) = @preset.settings.find_by!("key LIKE ?", "%/#{id}")

  def migrate
    migration = RebuildTrioAdjustments.new
    migration.suppress_messages { migration.up }
  end

  test "the yes-or-no answers become Trio's own words" do
    migrate

    assert_equal "None", setting("isfcr").data
    assert_equal "Disable", setting("smb").data
    assert_equal 80, setting("pct").data, "what was not asked differently is left alone"
  end

  test "a duration chip becomes a length with Enable Indefinitely off" do
    migrate

    assert_equal 120, setting("dur").data
    assert_equal false, setting("indef").data
  end

  test "an indefinite duration stays indefinite and takes Trio's default length" do
    setting("dur").update!(data: "Indefinite")

    migrate

    assert_equal true, setting("indef").data
    assert_equal 60, setting("dur").data
  end

  test "a custom SMB length reads as the override being on, unless SMBs were off anyway" do
    migrate

    assert_equal 45, setting("smbmin").data
    assert_equal 30, setting("uammin").data
    assert_equal false, setting("smbadv").data, "the pause was on, so the minutes did not apply"
  end

  test "a custom SMB length with SMBs left on turns the override on" do
    setting("smb").update!(data: false)

    migrate

    assert_equal "Don't Disable", setting("smb").data
    assert_equal true, setting("smbadv").data
    assert_equal 45, setting("smbmin").data
  end

  test "the log is converted where it can be and left as written where it cannot" do
    @sheet.update!(started_on: Date.current)
    log = lambda do |id, old, new|
      @sheet.entries.create!(kind: "change", setting_key: @preset.setting_key(id),
                             setting_name: id, changed_on: Date.current,
                             old_value: JSON.dump(old), new_value: JSON.dump(new))
    end
    yes_no = log.call("isfcr", true, false)
    chips = log.call("dur", "1 h", "8 h")
    indefinite = log.call("dur", "Indefinite", "30 min")

    migrate

    assert_equal "ISF/CR", yes_no.reload.old_data
    assert_equal "None", yes_no.new_data
    assert_equal [ 60, 480 ], [ chips.reload.old_data, chips.new_data ]
    assert_equal [ "Indefinite", 30 ], [ indefinite.reload.old_data, indefinite.new_data ]
  end

  test "running it twice changes nothing more" do
    migrate
    once = @preset.settings.reload.map { [ it.key, it.data ] }

    migrate

    assert_equal once, @preset.settings.reload.map { [ it.key, it.data ] }
  end

  test "an AndroidAPS sheet's presets are not touched" do
    Current.user.update!(aid_app: "androidaps")
    aaps = Therapy::Sheet.current
    preset = aaps.presets.create!(kind: "temp_target", name: "Hypo")
    Therapy::Seed.fill_preset(preset)
    before = preset.settings.map { [ it.key, it.data ] }

    migrate

    assert_equal before, preset.settings.reload.map { [ it.key, it.data ] }
  end
end
