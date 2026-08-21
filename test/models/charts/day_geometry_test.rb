require "test_helper"

class Charts::DayGeometryTest < ActiveSupport::TestCase
  test "midnight sits at the gutter and midnight again at the right edge" do
    assert_equal 46.0, Charts::DayGeometry.x(0)
    assert_equal 1000.0, Charts::DayGeometry.x(1440)
    assert_equal 523.0, Charts::DayGeometry.x(720)
  end

  test "x and minute round trip" do
    [ 0, 5, 455, 720, 1115, 1435 ].each do |minute|
      assert_equal minute, Charts::DayGeometry.minute_at(Charts::DayGeometry.x(minute)),
                   "#{minute} did not survive the round trip"
    end
  end

  test "a position left of the gutter clamps to the start of the day" do
    assert_equal 0, Charts::DayGeometry.minute_at(0)
    assert_equal 1439, Charts::DayGeometry.minute_at(2000)
  end

  test "gridlines land every three hours" do
    lines = Charts::DayGeometry.grid_lines

    assert_equal 8, lines.length
    assert_equal 46.0, lines.first
    assert_equal Charts::DayGeometry.x(1260), lines.last
  end

  test "the clock reads the way a person would say it" do
    assert_equal "12:00 am", Charts::DayGeometry.clock(0)
    assert_equal "12:30 am", Charts::DayGeometry.clock(30)
    assert_equal "7:35 am", Charts::DayGeometry.clock(455)
    assert_equal "12:00 pm", Charts::DayGeometry.clock(720)
    assert_equal "1:05 pm", Charts::DayGeometry.clock(785)
    assert_equal "11:59 pm", Charts::DayGeometry.clock(1439)
  end
end
