require "test_helper"

class Charts::AgpTest < ActiveSupport::TestCase
  LOW = 70.0
  HIGH = 180.0

  def slots_from(pairs)
    readings = pairs.map { |minute, value| { minute: minute, value: value } }
    Glucose::Slots.from_readings(readings, slot_minutes: Charts::Agp::SLOT_MINUTES,
                                percentiles: Charts::Agp::PERCENTILES)
  end

  def agp(pairs) = Charts::Agp.new(slots_from(pairs), low: LOW, high: HIGH, units: "mmol")

  test "a single slot is not yet a curve" do
    assert_not agp([ [ 0, 120 ] ]).any?
    assert_equal "", agp([ [ 0, 120 ] ]).median_line
  end

  test "the median line starts at the first slot and curves through the rest" do
    subject = agp([ [ 0, 120 ], [ 15, 140 ], [ 30, 160 ] ])

    path = subject.median_line
    assert path.start_with?("M 46.0 ")
    assert_equal 2, path.scan(" C ").length, "one cubic segment between each pair"
  end

  test "control points sit halfway between neighbours, so the curve cannot overshoot" do
    subject = agp([ [ 0, 120 ], [ 15, 120 ] ])

    # x of the first slot is 46, the second is 46 + 954/96 = 55.9
    assert_match(/C 51\.0 /, subject.median_line)
  end

  test "a band is its top edge, its bottom edge walked back, and closed" do
    subject = agp([ [ 0, 60 ], [ 0, 120 ], [ 0, 300 ],
                    [ 15, 60 ], [ 15, 120 ], [ 15, 300 ] ])

    band = subject.outer_band
    assert band.start_with?("M ")
    assert band.end_with?(" Z")
    assert_operator band.scan(" C ").length, :>=, 2
  end

  test "a wider spread makes a taller band" do
    narrow = agp([ [ 0, 118 ], [ 0, 122 ], [ 15, 118 ], [ 15, 122 ] ])
    wide = agp([ [ 0, 50 ], [ 0, 300 ], [ 15, 50 ], [ 15, 300 ] ])

    assert_operator wide.outer_band.length, :>, 0
    assert_operator narrow.outer_band.length, :>, 0
    # the wide one reaches nearer the top of the plot
    assert_operator wide.y(300), :<, narrow.y(122)
  end

  test "the scale matches the other day charts, so shapes are comparable" do
    subject = agp([])

    assert_in_delta Charts::Agp::TOP, subject.y(Charts::Agp::V_MAX_MGDL), 0.05
    assert_in_delta Charts::Agp::BOTTOM, subject.y(Charts::Agp::V_MIN_MGDL), 0.05
    assert_equal Charts::DayTrace::V_MAX_MGDL, Charts::Agp::V_MAX_MGDL
  end

  test "the target band spans the range and the guides are labelled" do
    subject = agp([ [ 0, 120 ], [ 15, 120 ] ])

    assert_equal subject.y(HIGH), subject.band_y
    assert_operator subject.band_height, :>, 0
    assert_equal [ "3.9", "10.0", "13.9" ], subject.guide_lines.map { it[:label] }
  end

  test "ninety six slots cover the day at a quarter hour each" do
    pairs = (0...1440).step(15).map { [ it, 120 ] }

    subject = agp(pairs)

    assert subject.any?
    assert_equal 96, subject.median_line.scan(" C ").length + 1
  end
end
