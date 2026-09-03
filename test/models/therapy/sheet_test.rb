require "test_helper"

# One sheet per AID app the user has ever had (SPEC §3.17, §8.11).
class Therapy::SheetTest < ActiveSupport::TestCase
  test "the sheet for the app the user runs is made on first ask and filled from its tree" do
    user = create_user(aid_app: "trio")
    Current.user = user

    sheet = Therapy::Sheet.current(user)

    assert_equal "trio", sheet.aid_app
    assert_equal "Trio", sheet.label
    assert_equal 59, sheet.settings.count
    assert_not sheet.started?
    assert_equal Therapy::Tree.for("trio").rows.map(&:key).sort, sheet.settings.pluck(:key).sort
  end

  test "asking twice gives the same sheet and does not fill it twice" do
    user = create_user(aid_app: "loop")
    Current.user = user

    first = Therapy::Sheet.current(user)
    second = Therapy::Sheet.current(user)

    assert_equal first.id, second.id
    assert_equal Therapy::Tree.for("loop").rows.length, second.settings.count
  end

  # Sidecar mode never learns what is behind the Nightscout it reads, so there
  # is nothing honest to keep a sheet of — and no tab either (§7.2).
  test "a user with no AID app has no sheet" do
    user = create_user(source_mode: "sidecar")
    Current.user = user

    assert_nil Therapy::Sheet.current(user)
    assert_nil Therapy::Sheet.current(nil)
    assert_equal 0, Therapy::Sheet.count
  end

  test "each app gets its own sheet, and one each" do
    User::AID_APPS.each { Therapy::Sheet.create_for(it) }

    assert_equal 3, Therapy::Sheet.count
    assert_equal [ 59, 17, 48 ],
                 User::AID_APPS.map { Therapy::Sheet.find_by!(aid_app: it).settings.count }

    duplicate = Therapy::Sheet.new(aid_app: "trio")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:aid_app], "has already been taken"
  end

  test "a sheet for an app nobody has heard of is refused" do
    assert_not Therapy::Sheet.new(aid_app: "openaps").valid?
    assert_raises ActiveRecord::StatementInvalid do
      Therapy::Sheet.new(aid_app: "openaps").save!(validate: false)
    end
  end

  # Class one is exactly the rows the app ships nothing for, and the first run
  # will not let tracking begin until every one is written down (§8.11.6).
  test "the blank rows are the ones the app ships no default for" do
    sheet = Therapy::Sheet.create_for("trio")

    assert_equal 12, sheet.blank_keys.length
    assert_equal Therapy::Tree.for("trio").class_one_rows.map(&:key).sort,
                 sheet.blank_keys.sort

    sheet.setting("therapy/iob").update!(state: "own", value: JSON.dump(3))
    assert_equal 11, sheet.reload.blank_keys.length
  end

  test "the sheet knows which tree it is a sheet of" do
    assert_equal "Trio", Therapy::Sheet.create_for("trio").tree.title
    assert_equal "AndroidAPS", Therapy::Sheet.create_for("androidaps").tree.title
    assert_equal "AndroidAPS", Therapy::Sheet.find_by!(aid_app: "androidaps").label
  end

  test "a started sheet says so and carries the day it started" do
    sheet = Therapy::Sheet.create_for("trio")
    assert_not sheet.started?

    sheet.update!(started_on: Date.new(2026, 9, 3))

    assert sheet.started?
    assert_equal Date.new(2026, 9, 3), sheet.started_on
  end

  test "deleting a sheet takes its settings, presets and timeline with it" do
    sheet = Therapy::Sheet.create_for("trio")
    preset = sheet.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(preset)
    sheet.entries.create!(kind: "origin", changed_on: Date.current)

    sheet.destroy!

    assert_equal 0, Therapy::Setting.count
    assert_equal 0, Therapy::Preset.count
    assert_equal 0, Therapy::Change.count
  end
end
