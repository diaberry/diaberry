require "test_helper"

# 112×26 of a day (SPEC §8.4.2). The geometry is asserted rather than eyeballed
# because a sparkline that lies is worse than no sparkline: the dot has to sit
# on the moment the row's words name.
class Charts::SparkTest < ActiveSupport::TestCase
  LOW = 70.0
  HIGH = 180.0

  def readings(minute_values)
    minute_values.map { |minute, value| { minute: minute, value: value } }
  end

  def spark(minute_values, focus: nil)
    Charts::Spark.new(readings(minute_values), low: LOW, high: HIGH, focus_minute: focus)
  end

  test "midnight is the left edge and the end of the day the right" do
    s = spark({ 0 => 120, 720 => 120, 1435 => 120 })
    points = s.path.scan(/[ML]([\d.]+) ([\d.]+)/)

    assert_in_delta 0.0, points.first.first.to_f, 0.01
    assert_in_delta 50.0, points[1].first.to_f, 0.01
    assert_in_delta 99.7, points.last.first.to_f, 0.05
  end

  test "the trace starts with a move and continues with lines" do
    assert_match(/\AM/, spark({ 0 => 120, 60 => 130, 120 => 140 }).path)
    assert_equal 2, spark({ 0 => 120, 60 => 130, 120 => 140 }).path.count("L")
  end

  test "the in-range band is where the range is, and never thinner than two" do
    s = spark({ 0 => 40, 720 => 300 })

    assert_operator s.band_y, :>, 2.0
    assert_operator s.band_height, :>=, 2.0
    assert_operator s.band_y + s.band_height, :<, 26.0
  end

  test "a day that never left range fills the band rather than vanishing into it" do
    s = spark({ 0 => 120, 720 => 130 })

    # The scale is the day's own, padded past the range on both sides, so the
    # band is most of the height and the flat trace runs through it.
    assert_operator s.band_height, :>, 10.0
  end

  test "about forty points is all it draws, however long the day was" do
    every_five = (0...1440).step(5).to_h { [ it, 120 ] }   # 288 readings

    points = spark(every_five).path.scan(/[ML]/).length

    # `SPARK_POINTS` is a target, not a cap: the stride is whole readings, so
    # 288 of them at every seventh gives 42. Forty-two points in 112 pixels is
    # the shape; 288 would be a tenth of the page in markup.
    assert_equal 42, points
    assert_operator points, :<, every_five.length / 6
  end

  test "a short day draws every reading it has" do
    assert_equal 6, spark((0...6).to_h { [ it * 60, 120 ] }).path.scan(/[ML]/).length
  end

  test "the dot marks the reading nearest the moment the row names" do
    s = spark({ 0 => 120, 120 => 55, 240 => 120 }, focus: 118)
    dot = s.dot

    assert_in_delta 8.3, dot[:x], 0.1, "the low at 2 am, not the reading at midnight"
    assert_equal "var(--coral-500)", dot[:fill]
  end

  test "the dot ties to the earlier reading" do
    s = spark({ 60 => 120, 180 => 120 }, focus: 120)

    assert_in_delta 4.2, s.dot[:x], 0.1
  end

  test "the dot says which side of the range the moment was on" do
    assert_equal "var(--coral-500)", spark({ 0 => 50 }, focus: 0).dot[:fill]
    assert_equal "var(--coral-500)", spark({ 0 => 65 }, focus: 0).dot[:fill]
    assert_equal "var(--green-500)", spark({ 0 => 120 }, focus: 0).dot[:fill]
    assert_equal "var(--green-500)", spark({ 0 => 180 }, focus: 0).dot[:fill], "the edge is in range"
    assert_equal "var(--violet-400)", spark({ 0 => 200 }, focus: 0).dot[:fill]
    assert_equal "var(--violet-400)", spark({ 0 => 300 }, focus: 0).dot[:fill]
  end

  test "a claim about the whole day draws no dot" do
    assert_nil spark({ 0 => 120, 720 => 130 }).dot
  end

  test "the dot sits on the trace it marks" do
    s = spark({ 0 => 120, 120 => 55, 240 => 200 }, focus: 120)
    on_path = s.path.scan(/[ML]([\d.]+) ([\d.]+)/).map { |x, y| [ x.to_f, y.to_f ] }

    assert_includes on_path, [ s.dot[:x], s.dot[:y] ]
  end

  test "a day with no readings draws its band and nothing else" do
    s = spark({})

    assert_not s.any?
    assert_equal "", s.path
    assert_nil s.dot
    assert_equal 2, s.band_y
    assert_equal 22, s.band_height
  end

  test "a day with no readings draws no dot even when asked for one" do
    assert_nil spark({}, focus: 480).dot
  end

  test "a flat day is a line rather than a division by zero" do
    s = spark({ 0 => 120, 720 => 120 }, focus: 0)

    assert_not_includes s.path, "NaN"
    assert_operator s.dot[:y], :>, 2.0
    assert_operator s.dot[:y], :<, 24.0
  end

  test "everything it draws stays inside the box" do
    [ { 0 => 40, 300 => 400, 700 => 120 }, { 0 => 120 }, { 0 => 54, 720 => 250 } ].each do |day|
      s = spark(day, focus: 300)
      ys = s.path.scan(/[ML][\d.]+ ([\d.]+)/).flatten.map(&:to_f) + [ s.dot[:y] ]

      ys.each do |y|
        assert_operator y, :>=, Charts::Spark::TOP
        assert_operator y, :<=, Charts::Spark::TOP + Charts::Spark::SPAN
      end
    end
  end
end
