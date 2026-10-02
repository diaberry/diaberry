require "test_helper"

# What an editor sent, read back into the shape the column stores (SPEC §8.11.3).
class Therapy::InputTest < ActiveSupport::TestCase
  def row(**attributes)
    Therapy::Row.new(**{ id: :x, name: "X", type: "num", section: "s" }.merge(attributes))
  end

  def read(row, value, **extra) = Therapy::Input.read(row, value, extra: extra, units: "mmol")

  test "an hour is a whole number from 0 to 23, and nothing else" do
    from = row(type: "hour")

    assert_equal 0, read(from, "0")
    assert_equal 7, read(from, "7")
    assert_equal 23, read(from, "23")
    assert_equal Therapy::Input::UNREADABLE, read(from, "24")
    assert_equal Therapy::Input::UNREADABLE, read(from, "7.5")
    assert_equal Therapy::Input::UNREADABLE, read(from, "")
  end

  test "a list that is the app's own has no Other" do
    open = row(type: "enum", options: %w[A B])
    closed = row(type: "enum", options: %w[A B], closed: true)

    assert_equal "Mine", read(open, Therapy::Input::OTHER, other: "Mine")
    assert_equal Therapy::Input::UNREADABLE, read(closed, Therapy::Input::OTHER, other: "Mine")
    assert_equal "B", read(closed, "B")
    assert_equal Therapy::Input::UNREADABLE, read(closed, "C")
  end

  test "a duration typed in minutes is stored in minutes" do
    length = row(unit: "min", hm: true, dec: 0, step: 5, min: 5, max: 1435)

    assert_equal 90, read(length, "90")
    assert_equal Therapy::Input::UNREADABLE, read(length, "1440")
  end

  # Values a Loop user really has, which a sheet that rounds them is not
  # recording. The pumps in Loop's list deliver 0.05 U (a pod) and 0.025 U/hr
  # under 1 U/hr (a Minimed 523).
  test "Loop's insulin amounts and carb ratio keep the places Loop's pickers give them" do
    tree = Therapy::Tree.for("loop")
    max_bolus = tree.row("therapy/maxbolus")
    max_basal = tree.row("therapy/maxbasal")
    basal = tree.row("therapy/basal")
    ratio = tree.row("therapy/cr")

    assert_equal 7.5, read(max_bolus, "7.5")
    assert_equal 12.25, read(max_bolus, "12.25")
    assert_equal 3.35, read(max_basal, "3.35")
    assert_equal 12, read(max_basal, "12")
    assert_equal Therapy::Input::UNREADABLE, read(max_basal, "36")
    assert_equal [ { "t" => "00:00", "v" => 6.5 } ], read(basal, nil, steps: [ { t: "00:00", v: "6.5" } ])
    assert_equal [ { "t" => "00:00", "v" => 0.825 } ], read(basal, nil, steps: [ { t: "00:00", v: "0.825" } ])
    assert_equal Therapy::Input::UNREADABLE, read(basal, nil, steps: [ { t: "00:00", v: "31" } ])
    assert_equal [ { "t" => "00:00", "v" => 12.3 } ], read(ratio, nil, steps: [ { t: "00:00", v: "12.3" } ])
  end

  test "a switch over a range reads its low and its high, and keeps them when it is off" do
    target = row(type: "boolnum", unit: "@g", range: true, min: 54, max: 250)

    assert_equal({ "on" => true, "val" => [ 141, 160 ] }, read(target, "7.8", on: "1", high: "8.9"))
    assert_equal Therapy::Input::UNREADABLE, read(target, "8.9", on: "1", high: "7.8"),
                 "a range the wrong way round is not a range"
    assert_equal Therapy::Input::UNREADABLE, read(target, "7.8", on: "1", high: "")
    assert_equal({ "on" => false, "val" => [ 141, 160 ] }, read(target, "7.8", on: nil, high: "8.9"),
                 "off keeps the pair it was holding")
  end
end
