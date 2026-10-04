require "test_helper"

class Charts::MiniProfileTest < ActiveSupport::TestCase
  LOW = 70.0
  HIGH = 180.0
  DAY = Date.new(2026, 8, 18) # a Tuesday

  def profile(pairs, tir: 50.0)
    readings = pairs.map { |minute, value| { minute: minute, value: value } }
    Charts::MiniProfile.new(date: DAY, readings: readings, low: LOW, high: HIGH, tir: tir)
  end

  test "a day with no readings draws nothing" do
    subject = profile([])

    assert_not subject.any?
    assert_empty subject.segments
  end

  test "a day inside range is one green run" do
    subject = profile((0...1440).step(30).map { [ it, 120 ] })

    assert_equal 1, subject.segments.length
    assert_equal :in, subject.segments.first.kind
    assert_equal "var(--green-600)", subject.segments.first.color
  end

  test "the line breaks into coloured runs where it leaves the range" do
    pairs = [ [ 0, 120 ], [ 30, 120 ], [ 60, 50 ], [ 90, 50 ], [ 120, 120 ], [ 150, 300 ], [ 180, 300 ] ]

    kinds = profile(pairs).segments.map(&:kind)

    assert_equal [ :in, :low, :in, :high ], kinds
  end

  test "runs join up rather than leaving gaps in the line" do
    [ [ [ 0, 120 ], [ 30, 120 ], [ 60, 50 ], [ 90, 50 ] ],
      [ [ 0, 120 ], [ 30, 120 ], [ 60, 50 ], [ 90, 50 ], [ 120, 120 ], [ 150, 300 ], [ 180, 300 ] ]
    ].each do |pairs|
      segments = profile(pairs).segments

      segments.each_cons(2) do |before, after|
        assert (before.points & after.points).any?,
               "a run must share a point with the next one, or the line breaks"
      end
    end
  end

  test "a lone reading is not a line" do
    # Every other reading is drawn, so two readings leave one point.
    assert_empty profile([ [ 0, 120 ], [ 30, 50 ] ]).segments
  end

  test "a colour change on the last drawn reading still leaves every run a line" do
    segments = profile([ [ 0, 120 ], [ 30, 120 ], [ 60, 50 ], [ 90, 50 ] ]).segments

    assert_equal [ :in, :low ], segments.map(&:kind)
    segments.each { assert_operator it.points.length, :>=, 2 }
  end

  test "very low and low both read as coral at this size" do
    assert_equal [ :low ], profile([ [ 0, 40 ], [ 30, 60 ], [ 60, 50 ] ]).segments.map(&:kind)
  end

  test "the weekday index puts the day in its own column, Monday first" do
    assert_equal 1, profile([]).weekday_index
    monday = Charts::MiniProfile.new(date: Date.new(2026, 8, 17), readings: [], low: LOW,
                                     high: HIGH, tir: 0)
    assert_equal 0, monday.weekday_index
  end

  test "the band and the plot stay inside the thumbnail" do
    subject = profile([ [ 0, 600 ], [ 30, 10 ] ])

    assert_operator subject.band_y, :>=, Charts::MiniProfile::TOP
    assert_operator subject.band_y + subject.band_height, :<=, Charts::MiniProfile::HEIGHT
    subject.segments.flat_map(&:points).each do |point|
      x, y = point.split(",").map(&:to_f)
      assert_operator x, :>=, 0
      assert_operator x, :<=, Charts::MiniProfile::WIDTH
      assert_operator y, :>=, 0
      assert_operator y, :<=, Charts::MiniProfile::HEIGHT
    end
  end
end
