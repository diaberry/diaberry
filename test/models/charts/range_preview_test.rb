require "test_helper"

# The strip behind the target-range steppers (SPEC §8.8.2). One seeded curve on
# both screens that draw it, so the only thing that ever moves is the white
# band — and the dots can never depend on how much data the reader happens to
# have, which is what once drew a six-reading day as six dots in the corner.
class Charts::RangePreviewTest < ActiveSupport::TestCase
  LOW = 70.0
  HIGH = 180.0
  POINTS = Charts::RangePreview::POINTS

  def preview(low: LOW, high: HIGH)
    Charts::RangePreview.for(low_mgdl: low, high_mgdl: high)
  end

  # The x spacing and POINTS belong to each other: together they are the width
  # of the strip, and one moving without the other leaves a gap or an overflow.
  test "the dots fill the strip from end to end" do
    points = preview.points

    assert_equal POINTS, points.length
    assert_in_delta 18.0, points.first.x, 0.01
    assert_in_delta 532.8, points.last.x, 0.01
    assert_operator points.last.x, :<, Charts::RangePreview::WIDTH
  end

  test "the curve is the same every time it is drawn" do
    assert_equal preview.points.map(&:y), preview.points.map(&:y)
  end

  # The band is the white window between the two steppers, and moving either
  # one is the whole point of the strip.
  test "a wider range is a taller band, higher up" do
    narrow = preview(low: 90.0, high: 160.0)
    wide   = preview(low: 70.0, high: 200.0)

    assert_operator wide.band_height, :>, narrow.band_height
    assert_operator wide.band_y, :<, narrow.band_y
  end

  test "every dot stays inside the plot" do
    top = Charts::RangePreview::TOP
    bottom = top + Charts::RangePreview::PLOT_HEIGHT

    preview.points.each do |point|
      assert_operator point.y, :>=, top
      assert_operator point.y, :<=, bottom
    end
  end

  # The recolouring: raise the ceiling and dots that were violet turn green.
  test "the same curve recolours under a different range" do
    tight = preview(low: 90.0, high: 140.0).points.map(&:bucket)
    loose = preview(low: 50.0, high: 260.0).points.map(&:bucket)

    assert_operator tight.count(:high), :>, loose.count(:high)
    assert_equal POINTS, loose.count(:target)
  end
end
