require "test_helper"

# What changed, in the words the timeline uses (SPEC §8.11.7, §8.11.4).
class Therapy::DiffTest < ActiveSupport::TestCase
  # The 24-hour clock these lines were written for; the 12-hour form is
  # asserted on its own below (SPEC §4.9).
  setup { Current.user = create_user(clock: "24h") }

  def row(**attributes)
    Therapy::Row.new(**{ id: :x, name: "X", type: "num", section: "s" }.merge(attributes))
  end

  def delta(row, old, new, units: "mmol", **options)
    Therapy::Diff.delta(row, old, new, units: units, **options)
  end

  def lines(row, old, new, units: "mmol")
    Therapy::Diff.lines(row, old, new, units: units)
  end

  def steps(*pairs)
    pairs.map { |time, value| { "t" => time, "v" => value } }
  end

  # ---- a scalar: one line, and the unit said once ----------------------

  test "a number reads old to new, with the unit once at the end" do
    assert_equal "30 → 90 min", delta(row(unit: "min", dec: 0), 30, 90)
    assert_equal "6 → 7 h", delta(row(unit: "h", dec: 0), 6, 7)
    assert_equal "1.2 → 1.3", delta(row(dec: 1), 1.2, 1.3)
    assert_equal "0 → 3 U", delta(row(unit: "U", dec: 0), 0, 3)
    assert_equal "80 → 100%", delta(row(unit: "%", dec: 0), 80, 100)
  end

  # "1.2 → 1.4" states the old number as a fact about the user's therapy. Where
  # the row was still standing on the app's own shipped value, it never was one
  # — Diaberry filled it in and nobody confirmed it — so the line says whose it
  # was (SPEC §8.11.4).
  test "a number moved off the app's own value says whose it was" do
    assert_equal "Trio's 1.2 → 1.4", delta(row(dec: 1), 1.2, 1.4, shipped: "Trio")
    assert_equal "Loop's 30 → 90 min", delta(row(unit: "min", dec: 0), 30, 90, shipped: "Loop")
    # And the second change to the same row moves off a number the user wrote.
    assert_equal "1.4 → 1.6", delta(row(dec: 1), 1.4, 1.6)
  end

  # A first write has no old value to point at, so there is nothing to say
  # whose it was — and a schedule is class one in every tree, so the app ships
  # nothing for it and there is no default to move off.
  test "nothing is claimed where there is no old value to claim" do
    assert_equal "written down as 6 U",
                 delta(row(unit: "U", dec: 0), nil, 6, first_write: true, shipped: "Trio")
  end

  test "a glucose value reads in the reader's own unit, both sides" do
    target = row(unit: "@g")

    assert_equal "6.1 → 8.9 mmol/L", delta(target, 110, 160)
    assert_equal "110 → 160 mg/dL", delta(target, 110, 160, units: "mgdl")
  end

  test "a toggle, an option and a line of text read as themselves" do
    assert_equal "Off → On", delta(row(type: "bool"), false, true)
    assert_equal "Logarithmic → Sigmoid",
                 delta(row(type: "enum", options: %w[Logarithmic Sigmoid]),
                       "Logarithmic", "Sigmoid")
    assert_equal "Weekday → Weekend", delta(row(type: "text"), "Weekday", "Weekend")
  end

  test "a toggle with a number under it reads both halves" do
    weighted = row(type: "boolnum", unit: "%", dec: 0)

    assert_equal "Off → On · 40%",
                 delta(weighted, { "on" => false, "val" => 35 }, { "on" => true, "val" => 40 })
    assert_equal "On · 35% → Off",
                 delta(weighted, { "on" => true, "val" => 35 }, { "on" => false, "val" => 35 })
  end

  test "a low-high pair reads as two ranges and one unit" do
    assert_equal "5.0–6.0 → 5.5–6.5 mmol/L",
                 delta(row(type: "range", unit: "@g"), [ 90, 108 ], [ 99, 117 ])
  end

  test "a scalar has no lines beneath it" do
    assert_empty lines(row(unit: "min", dec: 0), 30, 90)
    assert_empty lines(row(type: "bool"), false, true)
  end

  # ---- the first time a blank row gets a value -------------------------

  test "the first write says what was written down, because there is no old value" do
    assert_equal "written down as 7 U",
                 delta(row(unit: "U", dec: 0), nil, 7, first_write: true)
    assert_equal "written down as Fiasp",
                 delta(row(type: "enum", options: %w[Fiasp]), nil, "Fiasp", first_write: true)
    assert_equal "written down as 0.70–0.90 U/h  |  6 segments",
                 delta(row(type: "sched", unit: "U/h", dec: 2), [],
                       steps([ "00:00", 0.7 ], [ "06:00", 0.85 ], [ "12:30", 0.8 ],
                             [ "17:00", 0.9 ], [ "21:00", 0.85 ], [ "23:00", 0.75 ]),
                       first_write: true)
  end

  # ---- a schedule: never old to new ------------------------------------

  def basal = row(type: "sched", unit: "U/h", dec: 2)

  test "one segment's value moving is the whole delta, in one line" do
    was = steps([ "00:00", 0.7 ], [ "06:00", 0.9 ])
    now = steps([ "00:00", 0.7 ], [ "06:00", 0.85 ])

    assert_equal "06:00 · 0.90 → 0.85 U/h", delta(basal, was, now)
    assert_empty lines(basal, was, now), "one line is the delta, so there is nothing beneath"
  end

  test "a line says its time in the reader's clock, and matches on the stored one" do
    Current.user.update!(clock: "12h")
    was = steps([ "00:00", 0.7 ], [ "06:00", 0.9 ], [ "18:00", 0.8 ])
    now = steps([ "00:00", 0.7 ], [ "06:30", 0.9 ], [ "18:00", 0.75 ])

    assert_equal [ "6:00 am → 6:30 am · start moved", "6:00 pm · 0.80 → 0.75 U/h" ],
                 lines(basal, was, now)
  end

  test "several segments moving becomes a count, with the lines underneath" do
    was = steps([ "00:00", 0.7 ], [ "06:00", 0.9 ], [ "23:00", 0.8 ])
    now = steps([ "00:00", 0.7 ], [ "06:00", 0.85 ], [ "23:00", 0.75 ])

    assert_equal "2 segments changed", delta(basal, was, now)
    assert_equal [ "06:00 · 0.90 → 0.85 U/h", "23:00 · 0.80 → 0.75 U/h" ],
                 lines(basal, was, now)
  end

  test "a segment added and a segment removed each say so" do
    was = steps([ "00:00", 0.7 ], [ "12:30", 0.8 ])
    now = steps([ "00:00", 0.7 ], [ "12:30", 0.8 ], [ "18:00", 0.95 ])

    assert_equal "added 18:00 · 0.95 U/h", delta(basal, was, now)
    assert_equal "removed 18:00 · 0.95 U/h", delta(basal, now, was)
  end

  # A boundary that moved is one edit, not a removal and an addition that read
  # as a rewrite of the day.
  test "a start time moving with its value intact is one line, not two" do
    was = steps([ "00:00", 0.7 ], [ "07:30", 0.85 ])
    now = steps([ "00:00", 0.7 ], [ "08:00", 0.85 ])

    assert_equal "07:30 → 08:00 · start moved", delta(basal, was, now)
    assert_empty lines(basal, was, now)
  end

  test "a boundary moving and a value changing are two separate lines" do
    was = steps([ "00:00", 0.7 ], [ "07:30", 0.85 ], [ "21:00", 0.9 ])
    now = steps([ "00:00", 0.7 ], [ "08:00", 0.85 ], [ "21:00", 0.95 ])

    assert_equal "2 segments changed", delta(basal, was, now)
    assert_equal [ "07:30 → 08:00 · start moved", "21:00 · 0.90 → 0.95 U/h" ],
                 lines(basal, was, now)
  end

  test "the lines come in the order of the times they concern" do
    was = steps([ "00:00", 0.7 ], [ "06:00", 0.8 ], [ "12:00", 0.9 ], [ "20:00", 1.0 ])
    now = steps([ "00:00", 0.75 ], [ "12:00", 0.85 ], [ "20:00", 1.0 ], [ "22:00", 0.6 ])

    assert_equal [ "00:00 · 0.70 → 0.75 U/h", "removed 06:00 · 0.80 U/h",
                   "12:00 · 0.90 → 0.85 U/h", "added 22:00 · 0.60 U/h" ],
                 lines(basal, was, now)
  end

  test "a whole schedule written from nothing reads as segments added" do
    now = steps([ "00:00", 0.7 ], [ "06:00", 0.85 ])

    assert_equal "2 segments changed", delta(basal, [], now)
    assert_equal [ "added 00:00 · 0.70 U/h", "added 06:00 · 0.85 U/h" ],
                 lines(basal, [], now)
  end

  test "a glucose schedule diffs in the reader's own unit" do
    targets = row(type: "sched", unit: "@g")
    was = steps([ "00:00", 100 ], [ "07:30", 95 ])
    now = steps([ "00:00", 100 ], [ "07:30", 90 ])

    assert_equal "07:30 · 5.3 → 5.0 mmol/L", delta(targets, was, now)
    assert_equal "07:30 · 95 → 90 mg/dL", delta(targets, was, now, units: "mgdl")
  end

  test "a carb ratio schedule reads the way the seeded timeline does" do
    ratios = row(type: "sched", unit: "g/U", dec: 0)

    assert_equal "00:00 · 11 → 9 g/U",
                 delta(ratios, steps([ "00:00", 11 ]), steps([ "00:00", 9 ]))
  end

  test "a range-valued schedule diffs as pairs" do
    correction = Therapy::Row.new(id: :correction, name: "Correction Range", type: "sched",
                                  section: "therapy", unit: "@g", range: true)
    was = steps([ "00:00", [ 100, 120 ] ], [ "07:30", [ 95, 115 ] ])
    now = steps([ "00:00", [ 100, 120 ] ], [ "07:30", [ 90, 110 ] ])

    assert_equal "07:30 · 5.3–6.4 → 5.0–6.1 mmol/L", delta(correction, was, now)
  end

  # A change nobody could see is not a change. `record!` refuses to save one,
  # so this only guards the formatter.
  test "a value that reads the same is not a changed segment" do
    was = steps([ "00:00", 0.7 ], [ "06:00", 0.850 ])
    now = steps([ "00:00", 0.700 ], [ "06:00", 0.85 ])

    assert_empty lines(basal, was, now)
    assert_equal "0.70–0.85 U/h  |  2 segments", delta(basal, was, now)
  end

  test "a real tree row diffs out of its own tree" do
    tree = Therapy::Tree.for("trio")

    assert_equal "30 → 90 min", Therapy::Diff.delta(tree.row("algo/smbmin"), 30, 90,
                                                    units: "mmol")
    assert_equal "120 → 130%", Therapy::Diff.delta(tree.row("algo/asmax"), 1.2, 1.3,
                                                  units: "mmol")
    assert_equal "8.9 → 7.8 mmol/L", Therapy::Diff.delta(tree.row("algo/hbet"), 160, 140,
                                                         units: "mmol")
  end
end
