require "test_helper"

class Charts::SnailTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 19)
  CENTRE = Charts::Snail::CENTRE

  def snail(first, today: TODAY, last_year: today.year)
    Charts::Snail.new(first_day: first, today: today, last_year: last_year)
  end

  # A piece's corners: the outer edge's two ends and the inner edge's two, each
  # as its angle round the middle and its distance from it.
  def corners(d)
    outer, inner = d.delete_prefix("M").delete_suffix("Z").split("L")

    [ outer, inner ].flat_map do |edge|
      points = edge.scan(/-?\d+(?:\.\d+)?/).map(&:to_f).each_slice(2).to_a
      [ polar(points.first), polar(points.last) ]
    end
  end

  def polar((x, y)) = [ Math.atan2(y - CENTRE, x - CENTRE), Math.hypot(x - CENTRE, y - CENTRE) ]

  # How far `to` is clockwise of `from`, as the screen turns.
  def turned(from, to) = (to - from + Math::PI) % (2 * Math::PI) - Math::PI

  def piece(drawing, year, month) = drawing.pieces.find { it.year == year && it.month == month }

  test "each month meets the next with no hole between them" do
    drawing = snail(Date.new(2024, 1, 1))

    drawing.pieces.each_cons(2) do |one, after|
      _, outer_end, inner_start, _ = corners(one.d)
      outer_start, _, _, inner_end = corners(after.d)
      label = "#{one.year}-#{one.month} to #{after.year}-#{after.month}"

      assert_includes(-0.001..0.02, turned(outer_start[0], outer_end[0]), label)
      assert_includes(-0.001..0.02, turned(inner_end[0], inner_start[0]), label)
      assert_in_delta outer_start[1], outer_end[1], 0.3, label
    end
  end

  test "a date is at the same angle in every year, leap or not" do
    assert_in_delta Charts::Snail.position(Date.new(2023, 3, 1)) - 2023,
                    Charts::Snail.position(Date.new(2024, 3, 1)) - 2024, 1e-9
    assert_in_delta Charts::Snail.position(Date.new(2025, 12, 31)) - 2025,
                    Charts::Snail.position(Date.new(2028, 12, 31)) - 2028, 1e-9

    drawing = snail(Date.new(2023, 6, 1), today: Date.new(2026, 12, 31))
    (1..12).each do |month|
      starts = [ 2024, 2025, 2026 ].map { corners(piece(drawing, it, month).d).first[0] }

      starts.each_cons(2) { |a, b| assert_in_delta 0.0, turned(a, b), 0.002, "month #{month}" }
    end
  end

  test "January is on the left, and the turns grow outwards" do
    drawing = snail(Date.new(2023, 1, 1), today: Date.new(2026, 12, 31))

    january = [ 2024, 2025, 2026 ].map { corners(piece(drawing, it, 1).d).first }

    january.each { |angle, _| assert_in_delta 0.0, turned(angle, Math::PI), 0.002 }
    january.map(&:last).each_cons(2) { |inner, outer| assert_operator outer, :>, inner }
  end

  test "a leap day is drawn inside February" do
    drawing = snail(Date.new(2024, 2, 29), today: Date.new(2024, 2, 29), last_year: 2024)

    assert_equal [ [ 2024, 2 ] ], drawing.pieces.map { [ it.year, it.month ] }
  end

  test "there is a snail for every year the three can end with" do
    assert_equal [ 2026 ], Charts::Snail.windows(first: 2024, last: 2026)
    assert_equal [ 2025, 2026 ], Charts::Snail.windows(first: 2023, last: 2026)
    assert_equal (2019..2026).to_a, Charts::Snail.windows(first: 2017, last: 2026)
  end

  test "an older year ends its three, and the newest ones are never left for a recent one" do
    window = ->(year) { Charts::Snail.window_for(year, first: 2017, last: 2026) }

    assert_equal [ 2026, 2026, 2023, 2019, 2019 ], [ 2026, 2024, 2023, 2018, 2017 ].map(&window)
    assert_equal 2026, Charts::Snail.window_for(2024, first: 2024, last: 2026)
  end

  test "every window has its year in it" do
    [ 4, 7, 10, 20 ].each do |length|
      first = 2027 - length

      (first..2026).each do |year|
        window = Charts::Snail.window_for(year, first: first, last: 2026)
        drawing = snail(Date.new(first, 5, 1), last_year: window)

        assert_includes drawing.years, year, "#{length} years, #{year}"
        assert_operator drawing.years.length, :<=, 3
      end
    end
  end

  test "the arrows move three years, and stop at the ends" do
    older = ->(window) { Charts::Snail.older(window, first: 2017) }
    newer = ->(window) { Charts::Snail.newer(window, first: 2017, last: 2026) }

    assert_equal [ 2023, 2023 ], older.(2026)
    assert_equal [ 2019, 2019 ], older.(2022)
    assert_equal [ 2017, 2019 ], older.(2020)
    assert_nil older.(2019)

    assert_equal [ 2020, 2020 ], newer.(2019)
    assert_equal [ 2024, 2024 ], newer.(2021)
    assert_equal [ 2026, 2026 ], newer.(2025)
    assert_nil newer.(2026)
  end

  test "a phone shows fixed threes, each one a window the snail has" do
    group = ->(year) { Charts::Snail.group_for(year, first: 2017, last: 2026) }

    assert_equal [ 2026, 2026, 2023, 2023, 2020, 2019 ], [ 2026, 2024, 2023, 2021, 2020, 2017 ].map(&group)
    assert_equal 2026, Charts::Snail.group_for(2024, first: 2024, last: 2026)
    assert_empty (2017..2026).map(&group) - Charts::Snail.windows(first: 2017, last: 2026)
  end

  test "the small snail's box has no room for the season names" do
    drawing = snail(Date.new(2019, 3, 10))
    x, y, width, height = drawing.tight_box

    assert_equal x, y
    assert_equal width, height
    assert_operator width, :<, drawing.view_box[2]
    assert_in_delta 220, x + width / 2, 0.1
  end

  test "under three years the missing part is dotted and the snail can draw itself" do
    young = snail(Date.new(2026, 7, 6))

    assert young.early?
    assert young.track.start_with?("M")
    assert young.spine
    assert_equal [ 2026 ], young.years
    assert_equal [ 7, 8 ], young.pieces.map(&:month)
    assert_empty young.pills, "one year has no name to tell apart"
  end

  test "a full three years is neither dotted nor cut" do
    full = snail(Date.new(2023, 9, 1))

    assert_not full.early?
    assert_nil full.track
    assert_nil full.spine
    assert_equal Date.new(2024, 1, 1).year, full.pieces.first.year
    assert_equal 32, full.pieces.length
    assert_equal [ 2024, 2025, 2026 ], full.pills.map(&:year)
  end

  test "the mark for now belongs to the newest group only" do
    assert snail(Date.new(2020, 1, 1)).now
    assert_nil snail(Date.new(2020, 1, 1), last_year: 2023).now
  end

  test "a season's name slides out of the way of now, and only then" do
    angle = ->(word) { Math.atan2(word.y - CENTRE, word.x - CENTRE) }

    summer = snail(Date.new(2025, 1, 1), today: Date.new(2026, 8, 19))
    assert summer.now.mark
    assert_equal [ -90, 0, 90, 0 ], summer.seasons.map(&:turn)

    [ Date.new(2026, 12, 28), Date.new(2026, 1, 4), Date.new(2026, 4, 1), Date.new(2026, 6, 30),
      Date.new(2026, 10, 3) ].each do |today|
      drawing = snail(Date.new(2024, 1, 1), today: today)
      now = drawing.now
      nearest = drawing.seasons.map { turned(angle.(now.word), angle.(it)).abs }.min

      assert_nil now.mark, today.to_s
      assert_operator nearest, :>=, Charts::Snail::ROOM * 2 * Math::PI - 0.01, today.to_s
    end
  end

  test "a single day is still something to see" do
    start, finish = corners(snail(TODAY).pieces.sole.d).first(2)

    assert_operator turned(start[0], finish[0]), :>, 0.1
  end

  test "a year's name moves aside for the months under it" do
    pill = snail(Date.new(2024, 1, 1)).pills.find { it.year == 2025 }

    assert_equal [ 3, 4, 5 ], pill.aside.keys
  end

  test "it has the same size every year of a twenty-year history" do
    sizes = Charts::Snail.windows(first: 2007, last: 2026).drop(1).map do |window|
      snail(Date.new(2007, 3, 1), last_year: window).width_px
    end

    assert_operator sizes.max - sizes.min, :<=, 12
    assert_operator sizes.max, :<=, Charts::Snail::WIDEST_PX
  end
end
