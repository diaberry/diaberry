require "test_helper"

# The timeline, which is the actual product (SPEC §8.11.4).
class Therapy::TimelineTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "trio", units: "mmol", clock: "24h")
    @sheet = Therapy::Sheet.current
    @sheet.update!(started_on: Date.new(2025, 12, 14))
  end

  def log(key:, name:, on:, old: nil, new: nil, kind: "change", **extra)
    @sheet.entries.create!({ kind: kind, setting_key: key, setting_name: name,
                             changed_on: on,
                             old_value: old.nil? ? nil : JSON.dump(old),
                             new_value: new.nil? ? nil : JSON.dump(new) }.merge(extra))
  end

  def timeline(today: Date.new(2026, 9, 3))
    Therapy::Timeline.new(@sheet, units: "mmol", today: today)
  end

  test "there is no timeline until the user has started" do
    @sheet.update!(started_on: nil)
    log(key: "algo/asmax", name: "Autosens Max", on: Date.current, old: 1.2, new: 1.3)

    assert_not timeline.any?, "nothing is logged before the start, so nothing is shown"

    @sheet.update!(started_on: Date.current)
    assert timeline.any?
  end

  test "a started sheet with nothing logged yet shows nothing" do
    assert_not timeline.any?
  end

  # Several changes on one day share one dot and one date, and stack under it —
  # the shape the same-day warning is designed to produce.
  test "entries are newest first and grouped by the day they happened" do
    log(key: "algo/asmax", name: "Autosens Max", on: Date.new(2026, 7, 20), old: 1.2, new: 1.3)
    log(key: "algo/smbmin", name: "Max SMB Basal Minutes", on: Date.new(2026, 7, 20),
        old: 30, new: 90)
    log(key: "algo/dia", name: "Duration of Insulin Action", on: Date.new(2026, 8, 3),
        old: 6, new: 7)

    days = timeline.days

    assert_equal [ Date.new(2026, 8, 3), Date.new(2026, 7, 20) ], days.map(&:date)
    assert_equal [ "3 Aug", "20 Jul" ], days.map(&:label)
    assert_equal 1, days.first.entries.length
    assert_equal 2, days.last.entries.length
    # Newest write first within the day.
    assert_equal [ "Max SMB Basal Minutes", "Autosens Max" ],
                 days.last.entries.map(&:name)
  end

  # Months are always abbreviated so a long one cannot break the 84px column.
  test "a date reads as the day and three letters of the month" do
    log(key: "algo/dia", name: "DIA", on: Date.new(2026, 9, 1), old: 6, new: 7)

    assert_equal "1 Sep", timeline.days.sole.label
  end

  test "the year hangs under the date only where it changes" do
    log(key: "a", name: "A", on: Date.new(2026, 8, 3), old: 1, new: 2)
    log(key: "b", name: "B", on: Date.new(2025, 12, 20), old: 1, new: 2)
    log(key: "c", name: "C", on: Date.new(2025, 12, 14), old: 1, new: 2)

    days = timeline.days

    assert_equal [ false, true, false ], days.map(&:show_year?)
    assert_equal "2025", days[1].year
  end

  # On the first day, only when it is not this year — otherwise every timeline
  # would open by stating the obvious.
  test "the newest day states its year only when it is not this one" do
    log(key: "a", name: "A", on: Date.new(2025, 12, 20), old: 1, new: 2)

    assert timeline.days.sole.show_year?
    assert_not timeline(today: Date.new(2025, 12, 31)).days.sole.show_year?
  end

  # Each day draws its own segment from its dot to the next, so the line is
  # continuous with no stub below the last.
  test "every day but the last carries a length of spine" do
    log(key: "a", name: "A", on: Date.new(2026, 8, 3), old: 1, new: 2)
    log(key: "b", name: "B", on: Date.new(2026, 7, 20), old: 1, new: 2)
    log(key: "c", name: "C", on: Date.new(2026, 6, 14), old: 1, new: 2)

    assert_equal [ true, true, false ], timeline.days.map(&:spine?)
  end

  # ---- what a line says ------------------------------------------------

  test "a delta is computed from the values the entry stored" do
    log(key: "algo/smbmin", name: "Max SMB Basal Minutes", on: Date.current,
        old: 30, new: 90)

    entry = timeline.days.sole.entries.sole

    assert_equal "Max SMB Basal Minutes", entry.name
    assert_equal "30 → 90 min", entry.delta
    assert_empty entry.lines
  end

  # The entry knows it, so the line says it — and an entry written before the
  # column existed does not know, and says nothing rather than guess.
  test "a delta off the app's own value names the app" do
    log(key: "algo/asmax", name: "Autosens Max", on: Date.current,
        old: 1.2, new: 1.4, from_default: true)
    log(key: "algo/smbmin", name: "Max SMB Basal Minutes", on: Date.current,
        old: 30, new: 90, from_default: nil)

    deltas = timeline.days.sole.entries.map(&:delta)

    assert_includes deltas, "Trio's 120 → 140%"
    assert_includes deltas, "30 → 90 min"
  end

  # Nothing in the row holds "30 → 90 min", so switching unit reaches an entry
  # written a year ago.
  test "a glucose delta reads in whichever unit the reader uses now" do
    log(key: "algo/hbet", name: "Half Basal Exercise Target", on: Date.current,
        old: 160, new: 140)

    assert_equal "8.9 → 7.8 mmol/L", timeline.days.sole.entries.sole.delta

    Current.user.update!(units: "mgdl")
    subject = Therapy::Timeline.new(@sheet.reload, units: "mgdl", today: Date.current)
    assert_equal "160 → 140 mg/dL", subject.days.sole.entries.sole.delta
  end

  test "a schedule that moved in two places says how many, and then which" do
    log(key: "therapy/basal", name: "Basal Rates", on: Date.current,
        old: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.9 },
               { "t" => "23:00", "v" => 0.8 } ],
        new: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 },
               { "t" => "23:00", "v" => 0.75 } ])

    entry = timeline.days.sole.entries.sole

    assert_equal "2 segments changed", entry.delta
    assert_equal [ "06:00 · 0.90 → 0.85 U/hr", "23:00 · 0.80 → 0.75 U/hr" ], entry.lines
  end

  test "a schedule that moved in one place says it in the delta and nothing beneath" do
    log(key: "therapy/cr", name: "Carb Ratios", on: Date.current,
        old: [ { "t" => "00:00", "v" => 11 } ], new: [ { "t" => "00:00", "v" => 9 } ])

    entry = timeline.days.sole.entries.sole

    assert_equal "00:00 · 11 → 9 g/U", entry.delta
    assert_empty entry.lines
  end

  test "the first value a blank row got says what was written down" do
    log(key: "therapy/iob", name: "Max IOB", on: Date.current, kind: "written_down", new: 3)

    assert_equal "written down as 3 U", timeline.days.sole.entries.sole.delta
  end

  # Sheets started before 2026-09-11 carry one of these per section confirmed
  # before the start. Everything before the start is the origin's one line.
  test "a legacy kept-defaults entry is not a line" do
    log(key: "algo", name: "Algorithm", on: Date.current, kind: "kept_defaults", count: 23)
    log(key: nil, name: nil, on: Date.current, kind: "origin")

    assert_equal [ "You wrote your settings down" ],
                 timeline.days.sole.entries.map(&:name)
  end

  test "the origin is a starting point, not a change" do
    log(key: nil, name: nil, on: Date.new(2025, 12, 14), kind: "origin")

    day = timeline.days.sole
    entry = day.entries.sole

    assert day.origin?
    assert entry.origin?
    assert_equal "You wrote your settings down", entry.name
    assert_nil entry.delta
    assert_empty entry.lines
  end

  # It is where the record starts, so a change made the same day sits above it.
  test "the origin is the last line of the whole timeline" do
    log(key: nil, name: nil, on: Date.new(2025, 12, 14), kind: "origin")
    log(key: "therapy/iob", name: "Max IOB", on: Date.new(2025, 12, 14), old: 3, new: 4)
    log(key: "a", name: "A", on: Date.new(2026, 1, 5), old: 1, new: 2)

    last_day = timeline.days.last

    assert_equal [ "Max IOB", "You wrote your settings down" ],
                 last_day.entries.map(&:name)
    assert last_day.entries.last.origin?
  end

  test "switching app says only that, because that is the whole of it" do
    log(key: nil, name: "Switched from Trio to Loop", on: Date.current, kind: "app_switched")

    entry = timeline.days.sole.entries.sole

    assert_equal "Switched from Trio to Loop", entry.name
    assert_nil entry.delta
  end

  test "an entry with no reason offers to take one" do
    log(key: "algo/asmax", name: "Autosens Max", on: Date.current, old: 1.2, new: 1.3)
    log(key: "algo/asmin", name: "Autosens Min", on: Date.current, old: 0.7, new: 0.6,
        reason: "Trying it lower.")

    entries = timeline.days.sole.entries.index_by(&:name)

    assert_not entries["Autosens Max"].reason?
    assert_equal "Trying it lower.", entries["Autosens Min"].reason
  end

  # ---- the log has to survive the sheet changing under it --------------

  test "a preset's row still formats after the preset is gone" do
    preset = @sheet.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(preset)
    log(key: preset.setting_key("pct"), name: "Percentage of insulin needs",
        on: Date.current, old: 100, new: 80)
    preset.destroy!

    entry = timeline.days.sole.entries.sole

    assert_equal "Percentage of insulin needs", entry.name
    assert_equal "100 → 80%", entry.delta
  end

  # We know *what* changed; we simply do not claim to know how the numbers read.
  test "a row that has left the tree keeps its name and drops its delta" do
    log(key: "algo/since-renamed", name: "A Row Since Renamed", on: Date.current,
        old: 1, new: 2)

    entry = timeline.days.sole.entries.sole

    assert_equal "A Row Since Renamed", entry.name
    assert_nil entry.delta
    assert_empty entry.lines
  end
end
