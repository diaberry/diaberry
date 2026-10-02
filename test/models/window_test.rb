require "test_helper"

class WindowTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 19) # a Wednesday

  test "defaults to the last two weeks ending today" do
    window = Window.from_params({}, today: TODAY)

    assert_equal 14, window.days
    assert_equal Date.new(2026, 8, 6), window.start_date
    assert_equal TODAY, window.end_date
    assert_equal "Last 2 weeks", window.label
    assert window.current?
  end

  test "named labels for the three offered lengths" do
    assert_equal "Last 2 weeks",  Window.from_params({ length: "14" }, today: TODAY).label
    assert_equal "Last month",    Window.from_params({ length: "30" }, today: TODAY).label
    assert_equal "Last 3 months", Window.from_params({ length: "90" }, today: TODAY).label
  end

  test "an unoffered length falls back to two weeks" do
    assert_equal 14, Window.from_params({ length: "7" }, today: TODAY).days
    assert_equal 14, Window.from_params({ length: "nonsense" }, today: TODAY).days
  end

  test "a span inside one month reads as 4 – 17 Aug" do
    window = Window.from_params({ length: "14", start: "2026-08-01" }, today: TODAY)

    assert_equal Date.new(2026, 8, 1), window.start_date
    assert_equal Date.new(2026, 8, 14), window.end_date
    assert_equal "1 – 14 Aug", window.label
    assert_not window.current?
  end

  test "a span across two months names both" do
    window = Window.from_params({ length: "14", start: "2026-07-25" }, today: TODAY)

    assert_equal "25 Jul – 7 Aug", window.label
  end

  test "the year is appended when the window is not in the current year" do
    window = Window.from_params({ length: "14", start: "2025-03-02" }, today: TODAY)

    assert_equal "2 – 15 Mar, 2025", window.label
  end

  test "the year can follow without a comma, for a line that already has one" do
    window = Window.from_params({ length: "14", start: "2025-03-02" }, today: TODAY)

    assert_equal "2 – 15 Mar 2025", window.span_label(before_year: " ")
    assert_equal "2 – 15 Mar, 2025", window.span_label
    assert_equal "1 – 14 Aug", Window.from_params({ length: "14", start: "2026-08-01" }, today: TODAY).span_label(before_year: " ")
  end

  test "a window ending today keeps its named label even when given as a start" do
    window = Window.from_params({ length: "14", start: "2026-08-06" }, today: TODAY)

    assert_equal "Last 2 weeks", window.label
  end

  test "a window is truncated at today rather than running into the future" do
    window = Window.from_params({ length: "30", start: "2026-08-15" }, today: TODAY)

    assert_equal TODAY, window.end_date
    assert_equal 5, window.length
  end

  test "a start date in the future falls back to a window ending today" do
    window = Window.from_params({ length: "14", start: "2027-01-01" }, today: TODAY)

    assert_equal TODAY, window.end_date
  end

  test "the previous window is the same length immediately before" do
    window = Window.from_params({ length: "14" }, today: TODAY)
    previous = window.previous

    assert_equal Date.new(2026, 7, 23), previous.start_date
    assert_equal Date.new(2026, 8, 5), previous.end_date
    assert_equal 14, previous.length
  end

  test "stepping back and forward returns to the same window" do
    window = Window.from_params({ length: "30" }, today: TODAY)
    round_trip = window.previous_page.next_page

    assert_equal window.start_date, round_trip.start_date
    assert_equal window.end_date, round_trip.end_date
  end

  test "there is no next page from a window that ends today" do
    assert_nil Window.from_params({}, today: TODAY).next_page
  end

  test "windows are capped at 92 days" do
    assert_equal 92, Window.new(end_date: TODAY, days: 400, today: TODAY).days
  end

  test "period words name the shapes insights talk about" do
    assert_equal "day",      Window.new(start_date: TODAY, days: 1, today: TODAY).period_word
    assert_equal "week",     Window.new(end_date: TODAY, days: 7, today: TODAY).period_word
    assert_equal "2 weeks",  Window.new(end_date: TODAY, days: 14, today: TODAY).period_word
    assert_equal "month",    Window.new(end_date: TODAY, days: 30, today: TODAY).period_word
    assert_equal "3 months", Window.new(end_date: TODAY, days: 90, today: TODAY).period_word
    assert_equal "21 days",  Window.new(end_date: TODAY, days: 21, today: TODAY).period_word
  end

  # The nil is load-bearing: `default_url_options` puts the current window's
  # start on every link, so a window ending today has to cancel it by name.
  test "to_params nils the start date for a window ending today" do
    assert_equal({ length: 14, start: nil }, Window.from_params({}, today: TODAY).to_params)
    assert_equal({ length: 14, start: "2026-07-01" },
                 Window.from_params({ start: "2026-07-01" }, today: TODAY).to_params)
  end

  # ---- the default period (SPEC §8.4.4) --------------------------------

  test "the nearest offered length to a span, ties to the shorter" do
    { 0 => 14, 5 => 14, 13 => 14, 14 => 14,
      # 22 is eight days from both 14 and 30: the shorter wins.
      22 => 14, 23 => 30, 30 => 30,
      # 60 is thirty from both 30 and 90: the shorter again.
      60 => 30, 61 => 90, 90 => 90, 400 => 90 }.each do |span, expected|
      assert_equal expected, Window.nearest_length(span), "a span of #{span}"
    end
  end

  test "never having looked is a fortnight" do
    assert_equal 14, Window.nearest_length(nil)
  end

  test "a screen can name the length it falls back to" do
    today = Date.new(2026, 8, 21)

    assert_equal 30, Window.from_params({}, today: today, default_length: 30).days
    assert_equal 14, Window.from_params({}, today: today).days
  end

  test "a length in the URL always wins over the fallback" do
    today = Date.new(2026, 8, 21)

    assert_equal 14, Window.from_params({ length: "14" }, today: today, default_length: 90).days
    assert_equal 90, Window.from_params({ length: "90" }, today: today, default_length: 14).days
  end

  test "a fallback the control does not offer is still the fortnight" do
    today = Date.new(2026, 8, 21)

    assert_equal 14, Window.from_params({}, today: today, default_length: 45).days
    assert_equal 14, Window.from_params({}, today: today, default_length: nil).days
  end
end
