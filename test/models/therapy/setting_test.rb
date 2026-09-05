require "test_helper"

# The standing value of one setting, and the encryption that holds it
# (SPEC §3.19, §6.3).
class Therapy::SettingTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio")
    @sheet = Therapy::Sheet.current
  end

  # One column has to hold every type the tree has, so the value is JSON.
  test "every value shape the tree can produce round-trips" do
    shapes = {
      "therapy/iob" => 3,
      "algo/asmax" => 1.4,
      "devices/smooth" => true,
      "devices/insulintype" => "Fiasp",
      "algo/wtdd" => { "on" => true, "val" => 40 },
      "therapy/basal" => [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 } ],
      "therapy/targets" => [ { "t" => "00:00", "v" => 100 } ]
    }

    shapes.each do |key, value|
      setting = @sheet.setting(key)
      setting.data = value
      setting.state = "own"
      setting.save!

      assert_equal value, setting.reload.data, key
    end
  end

  test "a low-high pair and a schedule of pairs round-trip" do
    Current.user.update!(aid_app: "loop")
    sheet = Therapy::Sheet.current

    premeal = sheet.setting("therapy/premeal")
    premeal.update!(data: [ 90, 110 ], state: "own")
    assert_equal [ 90, 110 ], premeal.reload.data

    correction = sheet.setting("therapy/correction")
    correction.update!(state: "own",
                       data: [ { "t" => "00:00", "v" => [ 100, 120 ] },
                               { "t" => "07:30", "v" => [ 95, 115 ] } ])
    assert_equal [ 100, 120 ], correction.reload.data.first["v"]
  end

  test "a blank row holds nothing at all" do
    setting = @sheet.setting("therapy/targets")

    assert setting.blank?
    assert_not setting.written_down?
    assert_nil setting.data
    assert_nil setting.value
  end

  # False and zero are values. A row holding one has been written down.
  test "a value of false or zero is still a value" do
    smooth = @sheet.setting("devices/smooth")
    assert_equal false, smooth.data
    assert smooth.on_default?
    assert smooth.written_down?

    iob = @sheet.setting("therapy/iob")
    iob.update!(data: 0, state: "own")
    assert_equal 0, iob.reload.data
    assert iob.own?
    assert iob.written_down?
  end

  test "the three states are the only ones the column accepts" do
    setting = @sheet.setting("algo/asmax")

    Therapy::Setting::STATES.each do |state|
      setting.state = state
      assert setting.valid?, state
    end

    setting.state = "confirmed"
    assert_not setting.valid?
    assert_raises ActiveRecord::StatementInvalid do
      setting.save!(validate: false)
    end
  end

  test "one row per key per sheet, and the index says so" do
    assert_raises ActiveRecord::RecordNotUnique do
      Therapy::Setting.insert!({ therapy_sheet_id: @sheet.id, key: "algo/asmax",
                                 state: "own" })
    end
  end

  test "a setting knows which tree row it is" do
    assert_equal "Autosens Max", @sheet.setting("algo/asmax").row.name
    assert_equal "sched", @sheet.setting("therapy/basal").row.type
  end

  test "a preset's setting knows which template row it is" do
    preset = @sheet.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(preset)

    row = preset.settings.find { it.key.end_with?("/pct") }.row

    assert_equal "Percentage of insulin needs", row.name
    assert_equal "%", row.unit
  end

  # Every field of the sheet is sensitive: a basal rate says as much about a
  # person as a glucose reading does (SPEC §6.3).
  test "no value, reason or preset name is on disk in plaintext" do
    Current.user.update!(aid_app: "trio")
    @sheet.setting("therapy/basal").update!(
      state: "own", changed_on: Date.current,
      data: [ { "t" => "00:00", "v" => 0.775 }, { "t" => "06:00", "v" => 0.925 } ]
    )
    preset = @sheet.presets.create!(kind: "temp_target", name: "Zumba")
    Therapy::Seed.fill_preset(preset)
    @sheet.entries.create!(kind: "change", setting_key: "therapy/basal",
                           setting_name: "Basal Rates", changed_on: Date.current,
                           old_value: JSON.dump(0.685), new_value: JSON.dump(0.775),
                           reason: "Waking up low too often.")

    dump = raw_bytes("therapy_settings") + raw_bytes("therapy_presets") +
           raw_bytes("therapy_changes")

    [ "0.775", "0.925", "0.685", "Zumba", "Waking up low too often.", "Basal Rates" ]
      .each do |secret|
      assert_not_includes dump, secret, "#{secret} is readable in the database file"
    end

    # And the keys are deliberately *not* encrypted: they are the same for
    # everyone who runs the same app, and the sheet is read by them.
    assert_includes dump, "therapy/basal"
  end

  private

  # Every column of a table, straight out of SQLite, with no model in the way.
  # Every column, as SQLite holds it — minus the row timestamps, which are the
  # one thing in the dump that can carry a secret's digits by coincidence: a
  # row written at 09:06:30.925690 reads "0.925" and would fail a basal rate of
  # 0.925 about once in a few hundred runs.
  TIMESTAMP = /\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+/

  def raw_bytes(table)
    columns = Therapy::Setting.connection.columns(table).map(&:name)
    Therapy::Setting.connection
                    .select_rows("SELECT #{columns.join(', ')} FROM #{table}")
                    .flatten.map(&:to_s).join(" ").gsub(TIMESTAMP, "")
  end
end
