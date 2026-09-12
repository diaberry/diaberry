require "test_helper"

# One line of the timeline (SPEC §3.20, §8.11.4).
class Therapy::ChangeTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio")
    @sheet = Therapy::Sheet.current
  end

  def entry(**overrides)
    @sheet.entries.create!({ kind: "change", setting_key: "algo/smbmin",
                             setting_name: "Max SMB Basal Minutes",
                             changed_on: Date.new(2026, 7, 20),
                             old_value: JSON.dump(30), new_value: JSON.dump(90) }
                             .merge(overrides))
  end

  test "an entry keeps the values it moved between, not the line it reads as" do
    subject = entry(reason: "SMBs too timid after meals.")

    assert_equal 30, subject.reload.old_data
    assert_equal 90, subject.new_data
    assert_equal "SMBs too timid after meals.", subject.reason
    # Nothing here holds "30 → 90 min": that is computed at render time, so a
    # unit change or a copy fix reaches entries written a year ago.
    assert_not subject.respond_to?(:delta)
  end

  test "a schedule change keeps both whole lists" do
    was = [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.9 } ]
    now = [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 } ]
    subject = entry(setting_key: "therapy/basal", setting_name: "Basal Rates",
                    old_value: JSON.dump(was), new_value: JSON.dump(now))

    assert_equal was, subject.reload.old_data
    assert_equal now, subject.new_data
  end

  test "each kind of entry is accepted and the rest are refused" do
    Therapy::Change::KINDS.each do |kind|
      assert entry(kind: kind).valid?, kind
    end

    assert_not @sheet.entries.build(kind: "note", changed_on: Date.current).valid?
    assert_raises ActiveRecord::StatementInvalid do
      @sheet.entries.build(kind: "note", changed_on: Date.current).save!(validate: false)
    end
  end

  test "the first write of a blank row is its own kind, and carries no old value" do
    subject = entry(kind: "written_down", old_value: nil, new_value: JSON.dump(3))

    assert subject.first_write?
    assert_nil subject.reload.old_data
    assert_equal 3, subject.new_data
  end

  # No longer written; sheets started before 2026-09-11 still hold them.
  test "a legacy kept-defaults entry is neither shown nor a real change" do
    subject = @sheet.entries.create!(kind: "kept_defaults", setting_key: "algo",
                                     setting_name: "Algorithm", count: 23,
                                     changed_on: Date.current)

    assert subject.kept_defaults?
    assert_not_includes @sheet.entries.shown, subject
    assert_not_includes @sheet.entries.real_changes, subject
  end

  test "the origin entry is a starting point, not a change" do
    origin = @sheet.entries.create!(kind: "origin", changed_on: Date.new(2025, 12, 14))

    assert origin.origin?
    assert_nil origin.setting_key
  end

  # Several changes on one day share one dot and one date, and stack under it —
  # the shape the same-day warning is designed to produce.
  test "entries come back newest first, and newest write first within a day" do
    older = entry(changed_on: Date.new(2026, 3, 12))
    same_day_first = entry(changed_on: Date.new(2026, 7, 20))
    same_day_second = entry(changed_on: Date.new(2026, 7, 20))
    newest = entry(changed_on: Date.new(2026, 8, 3))

    assert_equal [ newest.id, same_day_second.id, same_day_first.id, older.id ],
                 @sheet.entries.map(&:id)
  end

  # The same-day warning counts what the user did, and starting to track is
  # not something they did to a setting.
  test "the origin is not counted among the day's real changes" do
    today = Date.current
    entry(changed_on: today)
    @sheet.entries.create!(kind: "origin", changed_on: today)

    assert_equal 2, @sheet.entries.on_day(today).count
    assert_equal 1, @sheet.entries.on_day(today).real_changes.count
  end

  test "an entry needs a day it happened on" do
    assert_not @sheet.entries.build(kind: "change").valid?
  end

  # "1.2 → 1.4" states the old number as a fact about the user's therapy. When
  # the row was still standing on the app's own shipped value, it never was one
  # — Diaberry filled it in and nobody confirmed it — so the entry remembers
  # that, because the patch is what destroys it (SPEC §8.11.4).
  test "an entry remembers whether the value it moved off was the app's own" do
    @sheet.update!(started_on: Date.current - 30)

    off_default = Therapy::Change.record!(sheet: @sheet, key: "algo/smbmin", value: 45)
    assert off_default.from_default?, "nobody had confirmed Trio's 30 minutes"

    # And the second change to the same row moves off a number the user wrote.
    off_own = Therapy::Change.record!(sheet: @sheet, key: "algo/smbmin", value: 60)
    assert_not off_own.from_default?
  end

  # An entry written before the column existed does not know, and a row's state
  # at the time cannot be recovered from anything that was stored.
  test "an entry that does not know says nothing" do
    assert_not entry(from_default: nil).from_default?
  end

  # The log has to survive the sheet changing under it: a row renamed in the
  # tree, or a preset removed.
  test "the name is kept beside the key, so a renamed row keeps its history" do
    subject = entry(setting_key: "algo/gone", setting_name: "A Row Since Renamed")

    assert_nil @sheet.tree.row(subject.setting_key)
    assert_equal "A Row Since Renamed", subject.reload.setting_name
  end
end
