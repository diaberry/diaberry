require "test_helper"

# The one place a therapy setting becomes a string (SPEC §8.11.7).
class Therapy::ValueTest < ActiveSupport::TestCase
  def row(**attributes)
    Therapy::Row.new(**{ id: :x, name: "X", type: "num", section: "s" }.merge(attributes))
  end

  def format(row, value, units: "mmol")
    Therapy::Value.format(row, value, units: units)
  end

  # ---- numbers ---------------------------------------------------------

  test "a number carries its unit, with a space, except a per-cent sign" do
    assert_equal "7 U", format(row(unit: "U", dec: 0), 7)
    assert_equal "0.70 U/h", format(row(unit: "U/h", dec: 2), 0.7)
    assert_equal "55 min", format(row(unit: "min", dec: 0), 55)
    assert_equal "6 h", format(row(unit: "h", dec: 0), 6)
    assert_equal "250 g", format(row(unit: "g", dec: 0), 250)
    # No space before %: it is not a word.
    assert_equal "20%", format(row(unit: "%", dec: 0), 20)
    assert_equal "100%", format(row(unit: "%", dec: 0), 100)
  end

  # A row that names no unit prints a bare number. Trio's own ratios do name
  # one: it stores 1.2 and its picker says 120 %, so those rows say `scale: 100`
  # and are tested below.
  test "a row with no unit prints a bare number" do
    assert_equal "1.2", format(row(dec: 1), 1.2)
    assert_equal "0.50", format(row(dec: 2), 0.5)
    assert_equal "1.3", format(row(dec: 1), 1.3)
    assert_equal "3.0", format(row(dec: 1), 3)
  end

  test "a scaled row stores the phone's ratio and shows it in per cent" do
    ratio = row(unit: "%", scale: 100, dec: 0, step: 0.05, min: 0.5, max: 2)

    assert_equal "120%", format(ratio, 1.2)
    assert_equal "85%", format(ratio, 0.85)
    assert_equal "35%", format(row(unit: "%", scale: 100, dec: 0), 0.35)
    assert_equal "120", Therapy::Value.bare(ratio, 1.2, units: "mmol")
    assert_equal "5", ratio.step_for("mmol").to_s
    assert_equal "50", ratio.min_for("mmol").to_s
    assert_equal "200", ratio.max_for("mmol").to_s
    assert_equal "Between 50 and 200%, in steps of 5.", Therapy::Value.bounds(ratio, units: "mmol")
  end

  # Trio writes a length of time as `1 h 30 m`, and the stepper moves in minutes.
  test "a duration reads as hours and minutes" do
    length = row(unit: "min", hm: true, dec: 0, step: 5, min: 5, max: 1435)

    assert_equal "45 m", format(length, 45)
    assert_equal "2 h", format(length, 120)
    assert_equal "1 h 30 m", format(length, 90)
    assert_equal "Between 5 m and 23 h 55 m, in steps of 5 min.",
                 Therapy::Value.bounds(length, units: "mmol")
    assert_equal "60 → 1 h 30 m".sub("60", "1 h"),
                 "#{Therapy::Value.bare(length, 60, units: "mmol")} → #{format(length, 90)}"
  end

  test "a duration goes into its field as minutes" do
    length = row(unit: "min", hm: true, dec: 0)

    assert_equal "90", Therapy::Value.field(length, 90, units: "mmol")
    assert_equal "7", Therapy::Value.field(row(dec: 0), 7, units: "mmol")
  end

  # The two boxes of a duration: an empty one is zero, so a whole hour is
  # `1` and an empty box, and half an hour is an empty box and `30`.
  test "a duration is whole hours and the minutes left over, each empty at zero" do
    assert_equal [ "2", "30" ], Therapy::Value.duration_parts(150)
    assert_equal [ "1", "" ], Therapy::Value.duration_parts(60)
    assert_equal [ "", "30" ], Therapy::Value.duration_parts(30)
    assert_equal [ "23", "55" ], Therapy::Value.duration_parts(1435)
    assert_equal [ "", "" ], Therapy::Value.duration_parts(nil)
    assert_equal [ "", "" ], Therapy::Value.duration_parts("Indefinite")
  end

  # A Duration used to be six chips, "Indefinite" among them, and the log still
  # holds what was written. It reads as written, not as zero minutes.
  test "an old word in a number's history reads as the word" do
    length = row(unit: "min", hm: true, dec: 0)

    assert_equal "Indefinite", format(length, "Indefinite")
    assert_equal "Indefinite → 2 h",
                 Therapy::Diff.delta(length, "Indefinite", 120, units: "mmol")
  end

  test "an hour of the day reads in the reader's own clock" do
    from = row(type: "hour")

    Current.user = create_user(clock: "12h")
    assert_equal "1 pm", format(from, 13)
    assert_equal "12 am", format(from, 0)
    Current.user.update!(clock: "24h")
    assert_equal "13:00", format(from, 13)
  end

  test "a number is shown to the places its row asks for" do
    assert_equal "0.85", format(row(dec: 2), 0.85)
    assert_equal "0.9", format(row(dec: 1), 0.85001)
    assert_equal "1", format(row(dec: 0), 1.4)
  end

  # ---- glucose (SPEC §4.1) ---------------------------------------------

  test "a glucose value is stored in mg/dL and read in the reader's own unit" do
    target = row(unit: "@g")

    assert_equal "6.1 mmol/L", format(target, 110)
    assert_equal "110 mg/dL", format(target, 110, units: "mgdl")
    assert_equal "8.9 mmol/L", format(target, 160)
    assert_equal "160 mg/dL", format(target, 160, units: "mgdl")
  end

  test "a sensitivity is glucose per unit of insulin, in either unit" do
    isf = row(unit: "@g/U")

    assert_equal "3.2 mmol/L/U", format(isf, 58)
    assert_equal "58 mg/dL/U", format(isf, 58, units: "mgdl")
  end

  # ---- the other types -------------------------------------------------

  test "a toggle reads On or Off" do
    toggle = row(type: "bool")

    assert_equal "On", format(toggle, true)
    assert_equal "Off", format(toggle, false)
  end

  test "a toggle with a number under it shows the number only when it is on" do
    weighted = row(type: "boolnum", unit: "%", dec: 0)

    assert_equal "On · 35%", format(weighted, { "on" => true, "val" => 35 })
    assert_equal "Off", format(weighted, { "on" => false, "val" => 35 })

    minutes = row(type: "boolnum", unit: "min", dec: 0)
    assert_equal "On · 55 min", format(minutes, { "on" => true, "val" => 55 })

    target = row(type: "boolnum", unit: "@g")
    assert_equal "On · 6.0 mmol/L", format(target, { "on" => true, "val" => 108 })
  end

  test "a chosen option and a line of text read as themselves" do
    assert_equal "Fiasp", format(row(type: "enum", options: %w[Fiasp Lyumjev]), "Fiasp")
    assert_equal "Weekday", format(row(type: "text"), "Weekday")
    # An option the user typed under Other… is still just what they typed.
    assert_equal "Omnipod 5", format(row(type: "enum", options: [ "Omnipod DASH" ]), "Omnipod 5")
  end

  test "a low-high pair reads as a range with an en dash" do
    range = row(type: "range", unit: "@g")

    assert_equal "6.7–8.3 mmol/L", format(range, [ 120, 150 ])
    assert_equal "120–150 mg/dL", format(range, [ 120, 150 ], units: "mgdl")
    # A pair whose ends round to one number is not a range.
    assert_equal "5.5 mmol/L", format(range, [ 99, 100 ])
    assert_equal "99–100 mg/dL", format(range, [ 99, 100 ], units: "mgdl")
  end

  # ---- schedules -------------------------------------------------------

  test "a schedule collapses to a span and a count" do
    basal = row(type: "sched", unit: "U/h", dec: 2)
    steps = [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 },
              { "t" => "12:30", "v" => 0.8 }, { "t" => "17:00", "v" => 0.9 },
              { "t" => "21:00", "v" => 0.85 }, { "t" => "23:00", "v" => 0.75 } ]

    assert_equal "0.70–0.90 U/h  |  6 segments", format(basal, steps)
  end

  test "a schedule of one segment reads plainly" do
    carbs = row(type: "sched", unit: "g/U", dec: 0)

    assert_equal "9 g/U", format(carbs, [ { "t" => "00:00", "v" => 9 } ])
  end

  test "a schedule whose segments are all the same is not a span" do
    basal = row(type: "sched", unit: "U/h", dec: 2)
    steps = [ { "t" => "00:00", "v" => 0.8 }, { "t" => "12:00", "v" => 0.8 } ]

    assert_equal "0.80 U/h  |  2 segments", format(basal, steps)
  end

  test "a range-valued schedule spans from its lowest low to its highest high" do
    correction = Therapy::Row.new(id: :correction, name: "Correction Range", type: "sched",
                                  section: "therapy", unit: "@g", range: true)
    steps = [ { "t" => "00:00", "v" => [ 100, 120 ] },
              { "t" => "07:30", "v" => [ 95, 115 ] } ]

    assert_equal "5.3–6.7 mmol/L  |  2 segments", format(correction, steps)
    assert_equal "95–120 mg/dL  |  2 segments", format(correction, steps, units: "mgdl")
    # And one segment of it reads as the pair it is.
    assert_equal "5.5–6.7 mmol/L",
                 format(correction, [ { "t" => "00:00", "v" => [ 100, 120 ] } ])
  end

  # ---- nothing written down --------------------------------------------

  test "a row with nothing written down reads as a dash" do
    assert_equal "—", format(row(unit: "U"), nil)
    assert_equal "—", format(row(type: "enum", options: %w[a]), nil)
    assert_equal "—", format(row(type: "enum", options: %w[a]), "")
    assert_equal "—", format(row(type: "sched", unit: "U/h"), [])
    assert_equal "—", format(row(type: "range", unit: "@g"), [])
    assert_equal "—", format(row(type: "text"), "   ")
  end

  # False and zero are values, and Trio's Max IOB really does ship at 0.
  test "a value of false or zero is not nothing" do
    assert_equal "Off", format(row(type: "bool"), false)
    assert_equal "0 U", format(row(unit: "U", dec: 0), 0)
    assert_equal "0%", format(row(unit: "%", dec: 0), 0)

    assert_not Therapy::Value.nothing?(row(type: "bool"), false)
    assert_not Therapy::Value.nothing?(row(unit: "U"), 0)
    assert Therapy::Value.nothing?(row(unit: "U"), nil)
  end

  # ---- the bare form, for the left of a delta --------------------------

  test "the bare form drops the unit so a delta says it once" do
    assert_equal "30", Therapy::Value.bare(row(unit: "min", dec: 0), 30, units: "mmol")
    assert_equal "6.1", Therapy::Value.bare(row(unit: "@g"), 110, units: "mmol")
    assert_equal "6.7–8.3", Therapy::Value.bare(row(type: "range", unit: "@g"), [ 120, 150 ],
                                                units: "mmol")
    # Everything else has no unit to drop, so it reads as it always does.
    assert_equal "Off", Therapy::Value.bare(row(type: "bool"), false, units: "mmol")
    assert_equal "Fiasp", Therapy::Value.bare(row(type: "enum", options: %w[Fiasp]), "Fiasp",
                                              units: "mmol")
  end

  # A change nobody could see is not a change, which is what stops a save from
  # logging one.
  test "two values that read the same are the same value" do
    target = row(unit: "@g")

    assert Therapy::Value.same?(target, 100, 100, units: "mmol")
    # 99 and 100 mg/dL are both 5.5 mmol/L.
    assert Therapy::Value.same?(target, 99, 100, units: "mmol")
    assert_not Therapy::Value.same?(target, 99, 100, units: "mgdl")
    assert_not Therapy::Value.same?(target, 100, 110, units: "mmol")

    rate = row(unit: "U/h", dec: 2)
    assert Therapy::Value.same?(rate, 0.7, 0.700, units: "mmol")
    assert_not Therapy::Value.same?(rate, 0.7, 0.75, units: "mmol")
  end

  # Why Save is grey, said as a range rather than as a refusal (SPEC §8.11.3):
  # the same sentence before you get it wrong as after, and one line for all
  # three ways a number can be refused — empty, out of bounds, off the step.
  test "the bounds read as what the field will take" do
    assert_equal "Between 0.00 and 5.00 U/h, in steps of 0.05.",
                 Therapy::Value.bounds(row(unit: "U/h", dec: 2, step: 0.05, min: 0, max: 5))

    # The step is printed to its own precision, not the row's: a carb ratio is
    # written in whole grams and moves half a gram at a time.
    assert_equal "Between 1 and 40 g/U, in steps of 0.5.",
                 Therapy::Value.bounds(row(unit: "g/U", step: 0.5, min: 1, max: 40))

    # Nothing to say about a step that is simply the finest the decimals allow.
    assert_equal "Between 1.0 and 3.0.",
                 Therapy::Value.bounds(row(dec: 1, step: 0.1, min: 1, max: 3))

    # One-sided, and unitless where the row is.
    assert_equal "30 min at most.", Therapy::Value.bounds(row(unit: "min", max: 30))
    assert_equal "1 U at least.", Therapy::Value.bounds(row(unit: "U", min: 1))
    assert_nil Therapy::Value.bounds(row(type: "text", unit: ""))
  end

  # A bound is already in the unit on screen — `min_for` resolved it — so it
  # must not be converted a second time, and a schedule's bounds are the bounds
  # of each of its segments rather than nothing at all.
  test "a glucose bound is converted once, whatever the row's type" do
    target = Therapy::Row.new(id: :t, name: "T", type: "sched", section: "s",
                              unit: "@g", min: 54, max: 216)

    assert_equal "Between 3.0 and 12.0 mmol/L.", Therapy::Value.bounds(target, units: "mmol")
    assert_equal "Between 54 and 216 mg/dL.", Therapy::Value.bounds(target, units: "mgdl")
  end

  test "a real tree row formats out of its own sheet" do
    Current.user = create_user(aid_app: "trio", units: "mmol")
    sheet = Therapy::Sheet.current
    tree = sheet.tree

    assert_equal "120%", Therapy::Value.format(tree.row("algo/asmax"),
                                              sheet.setting("algo/asmax").data)
    assert_equal "Off", Therapy::Value.format(tree.row("algo/smbhigh"),
                                              sheet.setting("algo/smbhigh").data)
    assert_equal "On · 6.1 mmol/L", Therapy::Value.format(tree.row("algo/smbhigh"),
                                                          { "on" => true, "val" => 110 })
    assert_equal "Off", Therapy::Value.format(tree.row("devices/smooth"),
                                              sheet.setting("devices/smooth").data)
    assert_equal "—", Therapy::Value.format(tree.row("therapy/basal"),
                                            sheet.setting("therapy/basal").data)
  end

  # Loop's formatter keeps no more places than a number has: `1 U/hr`, not
  # `1.00`, and a carb ratio of 12.3 is not forced to a whole gram.
  test "a trim row prints only the places it needs" do
    basal = row(unit: "U/hr", dec: 3, step: 0.025, min: 0, max: 30, trim: true)

    assert_equal "1 U/hr", format(basal, 1)
    assert_equal "0.85 U/hr", format(basal, 0.85)
    assert_equal "0.825 U/hr", format(basal, 0.825)
    assert_equal "0 U/hr", format(basal, 0)
    assert_equal "10 U/hr", format(basal, 10), "a whole number keeps its zeros"
    assert_equal "Between 0 and 30 U/hr, in steps of 0.025.",
                 Therapy::Value.bounds(basal, units: "mmol")

    ratio = row(unit: "g/U", dec: 1, step: 0.1, min: 2, max: 150, trim: true)
    assert_equal "12.3 g/U", format(ratio, 12.3)
    assert_equal "9 g/U", format(ratio, 9)
    assert_equal "Between 2 and 150 g/U.", Therapy::Value.bounds(ratio, units: "mmol")

    # Trio's own rows are untouched: they print every place they have.
    assert_equal "1.00 U/hr", format(row(unit: "U/hr", dec: 2), 1)
  end

  test "a switch over a range reads as On with the pair, or Off" do
    target = row(type: "boolnum", unit: "@g", range: true, min: 54, max: 250)

    assert_equal "Off", format(target, { "on" => false, "val" => [ 108, 108 ] })
    assert_equal "On · 6.0 mmol/L", format(target, { "on" => true, "val" => [ 108, 108 ] })
    assert_equal "On · 7.8–8.9 mmol/L", format(target, { "on" => true, "val" => [ 140, 160 ] })
    assert_equal "On · 140–160 mg/dL",
                 format(target, { "on" => true, "val" => [ 140, 160 ] }, units: "mgdl")
  end
end
