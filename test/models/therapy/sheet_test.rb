require "test_helper"

# One sheet per AID app the user has ever had (SPEC §3.17, §8.11).
class Therapy::SheetTest < ActiveSupport::TestCase
  test "the sheet for the app the user runs is made on first ask and filled from its tree" do
    user = create_user(aid_app: "trio")
    Current.user = user

    sheet = Therapy::Sheet.current(user)

    assert_equal "trio", sheet.aid_app
    assert_equal "Trio", sheet.label
    assert_equal 66, sheet.settings.count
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
    # AndroidAPS's 48 rows plus the six of the three temp targets it ships.
    assert_equal [ 66, 17, 54 ],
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

  # ---- switching AID app (SPEC §8.11.8) ---------------------------------

  # Nothing is migrated. A basal rate that came off a Trio screen is not a fact
  # about Loop, and the two apps do not even agree on which settings exist.
  test "switching app keeps the old sheet and starts a fresh one" do
    trio = Therapy::Sheet.create_for("trio")
    trio.update!(started_on: Date.new(2026, 1, 5))
    trio.setting("algo/asmax").update!(state: "own", data: 1.4,
                                       changed_on: Date.new(2026, 7, 20))
    trio.entries.create!(kind: "change", setting_key: "algo/asmax",
                         setting_name: "Autosens Max", changed_on: Date.new(2026, 7, 20),
                         old_value: JSON.dump(1.2), new_value: JSON.dump(1.4))

    loop_sheet = Therapy::Sheet.switch!(from: "trio", to: "loop")

    assert_equal "loop", loop_sheet.aid_app
    assert_equal 17, loop_sheet.settings.count
    assert_not loop_sheet.started?, "a fresh sheet starts where every sheet starts"

    # The old one is exactly as it was.
    trio.reload
    assert_equal Date.new(2026, 1, 5), trio.started_on
    assert_equal 1.4, trio.setting("algo/asmax").data
    assert_equal 1, trio.entries.count
  end

  test "the new sheet's log says which app was left behind" do
    trio = Therapy::Sheet.create_for("trio")
    trio.update!(started_on: Date.new(2026, 1, 5))

    loop_sheet = Therapy::Sheet.switch!(from: "trio", to: "loop")

    entry = loop_sheet.entries.sole
    assert_equal "app_switched", entry.kind
    assert_equal "Switched from Trio to Loop", entry.setting_name
    assert_equal Current.today, entry.changed_on
    assert_nil entry.setting_key
    # And nothing was written into the sheet that was left.
    assert_equal 0, trio.entries.count
  end

  # A sheet the user never started has nothing to say about what came before it.
  test "leaving a sheet that never started writes no line" do
    Therapy::Sheet.create_for("trio")

    loop_sheet = Therapy::Sheet.switch!(from: "trio", to: "loop")

    assert_equal 0, loop_sheet.entries.count
  end

  test "switching back finds the old sheet, with everything still on it" do
    trio = Therapy::Sheet.create_for("trio")
    trio.update!(started_on: Date.new(2026, 1, 5))
    trio.setting("therapy/iob").update!(state: "own", data: 3)
    Therapy::Sheet.switch!(from: "trio", to: "loop")
    Therapy::Sheet.find_by!(aid_app: "loop").update!(started_on: Current.today)

    back = Therapy::Sheet.switch!(from: "loop", to: "trio")

    assert_equal trio.id, back.id
    assert_equal Date.new(2026, 1, 5), back.started_on
    assert_equal 3, back.setting("therapy/iob").data
    assert_equal "Switched from Loop to Trio", back.entries.first.setting_name
    assert_equal 2, Therapy::Sheet.count, "and no third sheet was made"
  end

  # Back and forth in one day is one line, not a stutter under one dot.
  test "switching to the same app twice in a day writes one line" do
    Therapy::Sheet.create_for("trio").update!(started_on: Date.new(2026, 1, 5))
    Therapy::Sheet.switch!(from: "trio", to: "loop")
    Therapy::Sheet.switch!(from: "loop", to: "trio")

    loop_sheet = Therapy::Sheet.find_by!(aid_app: "loop")
    Therapy::Sheet.switch!(from: "trio", to: "loop")

    assert_equal 1, loop_sheet.entries.count
  end

  test "switching to the app already running does nothing at all" do
    trio = Therapy::Sheet.create_for("trio")
    trio.update!(started_on: Current.today)

    assert_nil Therapy::Sheet.switch!(from: "trio", to: "trio")
    assert_equal 0, trio.entries.count
    assert_equal 1, Therapy::Sheet.count
  end

  # A user who never picked an app, and a user who somehow loses theirs: no
  # sheet, no tab, and nothing lost when it comes back.
  test "a switch to no app at all leaves every sheet where it is" do
    trio = Therapy::Sheet.create_for("trio")
    trio.update!(started_on: Current.today)

    assert_nil Therapy::Sheet.switch!(from: "trio", to: nil)

    assert_equal 1, Therapy::Sheet.count
    assert_equal 66, trio.reload.settings.count
    assert trio.started?
  end

  test "the first app a user ever picks is not a switch" do
    sheet = Therapy::Sheet.switch!(from: nil, to: "trio")

    assert_equal "trio", sheet.aid_app
    assert_equal 0, sheet.entries.count
  end
end
