require "test_helper"

# Filling a sheet from its app's tree (SPEC §8.11.1, §8.11.6).
#
# An empty Therapy page is not an empty page: the loop app ships a value for
# most of its settings, and on a fresh install those values are correct.
class Therapy::SeedTest < ActiveSupport::TestCase
  test "a fresh sheet holds every row of its tree, blank only where the app ships nothing" do
    User::AID_APPS.each do |app|
      sheet = Therapy::Sheet.create_for(app)
      tree = Therapy::Tree.for(app)

      # The tree's own rows, plus the rows of any preset the app ships —
      # AndroidAPS's three temp targets, and nothing for the other two.
      shipped_rows = tree.shipped_presets.sum { tree.preset_template(it.kind).rows.length }

      assert_equal tree.rows.length + shipped_rows, sheet.settings.count, app
      assert_equal tree.class_one_rows.length, sheet.settings.blank_rows.count, app
      assert_equal tree.rows.length - tree.class_one_rows.length,
                   sheet.settings.on_defaults.count, app
      assert_equal shipped_rows, sheet.settings.own.count,
                   "#{app}: nothing but a shipped preset is the user's own yet"
    end
  end

  test "the counts are the ones the first run gates on" do
    assert_equal 12, Therapy::Sheet.create_for("trio").settings.blank_rows.count
    assert_equal 13, Therapy::Sheet.create_for("loop").settings.blank_rows.count
    assert_equal 13, Therapy::Sheet.create_for("androidaps").settings.blank_rows.count
  end

  test "a defaulted row holds the app's own shipped value" do
    sheet = Therapy::Sheet.create_for("trio")

    assert_equal 1.2, sheet.setting("algo/asmax").data
    assert_equal false, sheet.setting("devices/smooth").data
    assert_equal "Rapid-Acting", sheet.setting("algo/icurve").data
    assert_equal({ "on" => false, "val" => 35 }, sheet.setting("algo/wtdd").data)
    # Glucose values are stored canonically, in mg/dL (SPEC §4.1).
    assert_equal 110, sheet.setting("algo/smbhightgt").data
    assert_equal 160, sheet.setting("algo/hbet").data
  end

  test "AndroidAPS's sheet ships the SMB family on" do
    sheet = Therapy::Sheet.create_for("androidaps")

    assert_equal true, sheet.setting("algo/smb").data
    assert_equal true, sheet.setting("algo/uam").data
    assert_equal false, sheet.setting("algo/smbhightt").data
  end

  # Additive on purpose: a line added to a tree later gets its row on the next
  # call, and a row the user has already written down is never touched.
  test "filling again adds nothing and overwrites nothing" do
    sheet = Therapy::Sheet.create_for("trio")
    sheet.setting("algo/asmax").update!(data: 1.4, state: "own",
                                        changed_on: Date.new(2026, 7, 20))
    before = sheet.settings.order(:key).map { [ it.key, it.value, it.state ] }

    assert_equal 0, Therapy::Seed.fill(sheet)

    assert_equal before, sheet.reload.settings.order(:key).map { [ it.key, it.value, it.state ] }
    assert_equal 1.4, sheet.setting("algo/asmax").data
    assert_equal "own", sheet.setting("algo/asmax").state
  end

  test "a row missing from an older sheet is added without disturbing the rest" do
    sheet = Therapy::Sheet.create_for("trio")
    sheet.setting("algo/noisy").destroy!
    assert_equal 58, sheet.reload.settings.count

    assert_equal 1, Therapy::Seed.fill(sheet)

    assert_equal 59, sheet.reload.settings.count
    assert_equal 1.3, sheet.setting("algo/noisy").data
  end

  # A preset is an object the user built, so every value in it is theirs by
  # construction — none of it is a default standing in (§8.11.5).
  test "a new preset gets its template rows at their defaults, all of them the user's own" do
    sheet = Therapy::Sheet.create_for("trio")
    preset = sheet.presets.create!(kind: "adjustment", name: "Sleep")

    assert_equal 6, Therapy::Seed.fill_preset(preset)

    assert_equal 6, preset.settings.count
    assert preset.settings.all?(&:own?)
    assert_equal [ "preset:#{preset.id}/pct", "preset:#{preset.id}/dur",
                   "preset:#{preset.id}/target", "preset:#{preset.id}/isfcr",
                   "preset:#{preset.id}/smb", "preset:#{preset.id}/smbmin" ],
                 preset.settings.map(&:key)
    assert_equal 100, preset.settings.first.data
    assert_equal({ "on" => false, "val" => 108 },
                 preset.settings.find { it.key.end_with?("/target") }.data)
  end

  test "two presets with the same name keep their own values" do
    sheet = Therapy::Sheet.create_for("androidaps")
    first = sheet.presets.create!(kind: "temp_target", name: "Walk", position: 0)
    second = sheet.presets.create!(kind: "temp_target", name: "Walk", position: 1)
    Therapy::Seed.fill_preset(first)
    Therapy::Seed.fill_preset(second)

    first.settings.find { it.key.end_with?("/tgt") }.update!(data: 160)

    assert_equal 160, first.settings.find { it.key.end_with?("/tgt") }.reload.data
    assert_equal 144, second.settings.find { it.key.end_with?("/tgt") }.reload.data
  end

  test "removing a preset takes its rows with it and leaves the sheet's own alone" do
    sheet = Therapy::Sheet.create_for("trio")
    preset = sheet.presets.create!(kind: "temp_target", name: "Gym")
    Therapy::Seed.fill_preset(preset)
    assert_equal 61, sheet.reload.settings.count

    preset.destroy!

    assert_equal 59, sheet.reload.settings.count
    assert_equal 1.2, sheet.setting("algo/asmax").data
  end

  test "a sheet with no tree fills nothing rather than raising" do
    sheet = Therapy::Sheet.new(aid_app: "trio")
    sheet.save!(validate: false)
    sheet.update_columns(aid_app: "trio")

    # A preset of a kind this app has no template for.
    preset = sheet.presets.create!(kind: "preset", name: "Nothing")
    assert_equal 0, Therapy::Seed.fill_preset(preset)
    assert_equal 0, preset.settings.count
  end
end

# The three temp targets on every AndroidAPS phone (2026-09-03). They
# are numbers in settings rather than objects the user built, but a sheet that
# said "None yet" was wrong about what the loop can already do.
class Therapy::ShippedPresetsTest < ActiveSupport::TestCase
  test "an AndroidAPS sheet ships Eating Soon, Activity and Hypo" do
    sheet = Therapy::Sheet.create_for("androidaps")

    assert_equal [ "Eating Soon", "Activity", "Hypo" ], sheet.presets.map(&:name)
    assert sheet.presets.all? { it.kind == "temp_target" }
    assert_equal [ 0, 1, 2 ], sheet.presets.map(&:position)
  end

  test "each ships the numbers AndroidAPS itself ships, and they are the user's own" do
    sheet = Therapy::Sheet.create_for("androidaps")
    values = sheet.presets.to_h do |preset|
      [ preset.name, %w[tgt dur].map { sheet.setting(preset.setting_key(it)).data } ]
    end

    assert_equal({ "Eating Soon" => [ 90, 45 ], "Activity" => [ 140, 90 ],
                   "Hypo" => [ 160, 60 ] }, values)
    assert sheet.settings.where.not(therapy_preset_id: nil).all? { it.own? }
  end

  test "Trio and Loop ship none, because their apps ship none" do
    assert_empty Therapy::Sheet.create_for("trio").presets
    assert_empty Therapy::Sheet.create_for("loop").presets
  end

  # `Seed.fill` runs again whenever a row is added to a tree, so it must not be
  # the thing that ships these.
  test "a preset the user removes stays removed" do
    sheet = Therapy::Sheet.create_for("androidaps")
    sheet.presets.find { it.name == "Hypo" }.destroy!

    Therapy::Seed.fill(sheet.reload)

    assert_equal [ "Eating Soon", "Activity" ], sheet.reload.presets.map(&:name)
  end
end
