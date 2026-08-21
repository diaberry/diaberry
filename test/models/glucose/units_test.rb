require "test_helper"

class Glucose::UnitsTest < ActiveSupport::TestCase
  test "mmol display is one decimal place" do
    assert_equal "7.8", Glucose::Units.format(140, units: "mmol")
    assert_equal "3.9", Glucose::Units.format(70, units: "mmol")
    assert_equal "10.0", Glucose::Units.format(180, units: "mmol")
    assert_equal "3.0", Glucose::Units.format(54, units: "mmol")
    assert_equal "13.9", Glucose::Units.format(250, units: "mmol")
  end

  test "mg/dL display is a whole number" do
    assert_equal "140", Glucose::Units.format(140, units: "mgdl")
    assert_equal "70", Glucose::Units.format(70, units: "mgdl")
    assert_equal "141", Glucose::Units.format(140.6, units: "mgdl")
  end

  test "a missing value reads as an em dash" do
    assert_equal "—", Glucose::Units.format(nil, units: "mmol")
    assert_equal "—", Glucose::Units.format(nil, units: "mgdl")
  end

  test "the unit can be appended" do
    assert_equal "7.8 mmol/L", Glucose::Units.format(140, units: "mmol", with_unit: true)
    assert_equal "140 mg/dL", Glucose::Units.format(140, units: "mgdl", with_unit: true)
  end

  test "display values convert both ways" do
    assert_in_delta 7.8, Glucose::Units.display(140, units: "mmol"), 0.05
    assert_equal 140, Glucose::Units.display(140, units: "mgdl")
    assert_equal 140, Glucose::Units.to_mgdl(7.77, units: "mmol")
    assert_equal 140, Glucose::Units.to_mgdl(140, units: "mgdl")
  end

  test "target-range boundaries keep full precision so 0.1 mmol steps round-trip" do
    mgdl = Glucose::Units.range_to_mgdl(3.9, units: "mmol")

    assert_in_delta 70.27, mgdl, 0.01
    assert_equal "3.9", Glucose::Units.format(mgdl, units: "mmol")
  end

  test "every 0.1 mmol step between the bounds survives the round trip" do
    (30..139).each do |tenths|
      mmol = tenths / 10.0
      mgdl = Glucose::Units.range_to_mgdl(mmol, units: "mmol")
      assert_equal format("%.1f", mmol), Glucose::Units.format(mgdl, units: "mmol"),
                   "#{mmol} mmol/L did not survive the round trip"
    end
  end

  test "the default range reads as the clinic default in both units" do
    assert_equal "3.9–10.0", Glucose::Units.range_label(70.0, 180.0, units: "mmol")
    assert_equal "70–180", Glucose::Units.range_label(70.0, 180.0, units: "mgdl")
  end

  test "bounds are expressed in mg/dL for storage comparisons" do
    assert_in_delta 54.05, Glucose::Units.low_bounds_mgdl.begin, 0.01
    assert_in_delta 100.9, Glucose::Units.low_bounds_mgdl.end, 0.01
    assert_in_delta 126.13, Glucose::Units.high_bounds_mgdl.begin, 0.01
    assert_in_delta 250.45, Glucose::Units.high_bounds_mgdl.end, 0.01
    assert_in_delta 18.02, Glucose::Units.min_gap_mgdl, 0.01
  end

  test "labels and unit predicates" do
    assert_equal "mmol/L", Glucose::Units.label("mmol")
    assert_equal "mg/dL", Glucose::Units.label("mgdl")
    assert Glucose::Units.mgdl?("mgdl")
    assert_not Glucose::Units.mgdl?("mmol")
  end
end
