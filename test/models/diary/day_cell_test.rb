require "test_helper"

# One square of the calendar, and what it says about a day that has holes in it
# (SPEC §8.2.2).
class Diary::DayCellTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
  end

  test "a finished day with a real hole draws a warm slice proportional to it" do
    cell = cell_for(gap_minutes: 360)

    segments = cell.bar_segments

    assert_equal "var(--warm-200)", segments.last.last
    assert_in_delta 25.0, segments.last.first, 0.001, "six hours of a nominal day"
    assert_in_delta 100.0, segments.sum(&:first), 0.001
    # The colours keep their proportions to each other, in the space left.
    assert_in_delta 75.0, segments[0...-1].sum(&:first), 0.001
    assert_nil cell.partial_note, "the hollow says it; the card does not"
  end

  test "a day of scattered missed reads draws no slice" do
    cell = cell_for(gap_minutes: 90)

    assert_equal 3, cell.bar_segments.length
    assert_no_match(/warm-200/, cell.bar_segments.to_s)
    assert_nil cell.partial_note
  end

  test "today draws the transparent remainder, not the warm slice" do
    cell = cell_for(gap_minutes: 360, today: DAY, minutes_elapsed: 720)

    segments = cell.bar_segments

    assert_equal "transparent", segments.last.last
    assert_no_match(/warm-200/, segments.to_s)
    assert_equal "so far today", cell.partial_note
  end

  private

  def cell_for(gap_minutes:, today: nil, minutes_elapsed: nil)
    stat = DayStat.new(day: DAY, readings_count: 200, expected_count: 288,
                       pct_low: 10.0, pct_vlow: 0.0, pct_target: 70.0,
                       pct_high: 20.0, pct_vhigh: 0.0, gap_minutes: gap_minutes)
    Diary::DayCell.new(date: DAY, stat: stat, today: today, minutes_elapsed: minutes_elapsed)
  end
end
