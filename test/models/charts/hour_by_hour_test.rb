require "test_helper"

class Charts::HourByHourTest < ActiveSupport::TestCase
  # Three readings in the 08:00 slot, one in the 14:00 slot.
  def slots
    Glucose::Slots.from_readings([
      { minute: 8 * 60, value: 100 }, { minute: 8 * 60 + 5, value: 120 },
      { minute: 8 * 60 + 10, value: 140 },
      { minute: 14 * 60, value: 200 }
    ])
  end

  def chart(mode: "usual")
    Charts::HourByHour.new(slots, low: 70.0, high: 180.0, units: "mmol", mode: mode)
  end

  test "bars exist only for slots with readings" do
    assert_equal 2, chart.bars.length
    assert_equal [ 8 * 60, 14 * 60 ], chart.bars.map(&:from_minute)
  end

  test "usual range draws two layers, full range adds the outermost" do
    assert_equal 2, chart.bars.first.layers.length
    assert_equal 3, chart(mode: "full").bars.first.layers.length
  end

  test "an unknown mode falls back to usual" do
    assert_equal "usual", chart(mode: "everything!").mode
  end

  test "the median tick sits at the slot's median value" do
    bar = chart.bars.first
    median_y = chart.y(120) - Charts::HourByHour::MEDIAN_THICKNESS
    assert_in_delta median_y, bar.median_y, 0.1
  end

  test "layers stack palest outward and never invert" do
    chart(mode: "full").bars.each do |bar|
      tops = bar.layers.map { it[:y] }
      assert_equal tops.sort, tops, "outer layers start above inner ones"
      bar.layers.each { assert_operator it[:height], :>=, 1.0 }
    end
  end

  test "guide lines mark the range edges and the very-high threshold" do
    labels = chart.guide_lines.map { it[:label] }
    assert_equal [ "3.9", "10.0", "13.9" ], labels
  end
end
