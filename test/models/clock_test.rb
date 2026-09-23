require "test_helper"

# The one formatter for a time of day (SPEC §4.9). Every 12-hour string here is
# what the screens printed before `Clock` existed; the characterization walk
# that proved it against the old copies lives in the commit that introduced it.
class ClockTest < ActiveSupport::TestCase
  test "the clock reads the way a person would say it" do
    assert_equal "12:00 am", Clock.time(0, format: "12h")
    assert_equal "12:30 am", Clock.time(30, format: "12h")
    assert_equal "7:35 am", Clock.time(455, format: "12h")
    assert_equal "12:00 pm", Clock.time(720, format: "12h")
    assert_equal "1:05 pm", Clock.time(785, format: "12h")
    assert_equal "11:59 pm", Clock.time(1439, format: "12h")
  end

  test "exactly 1440 is the end of the day, and anything else wraps" do
    assert_equal "12:00 am", Clock.time(1440, format: "12h")
    assert_equal "1:00 am", Clock.time(1500, format: "12h")
    assert_equal "11:30 pm", Clock.time(-30, format: "12h")
  end

  test "the loop light and the updater write 24-hour as strftime did" do
    [ 0, 5, 455, 842, 1439 ].each do |m|
      at = Time.utc(2026, 9, 22) + m.minutes
      assert_equal at.strftime("%H:%M"), Clock.time(m, format: "24h")
    end
  end

  test "a whole hour drops the minutes, and midnight closing a window is am" do
    assert_equal "12 am", Clock.hour(0, format: "12h")
    assert_equal "2 am", Clock.hour(2, format: "12h")
    assert_equal "12 pm", Clock.hour(12, format: "12h")
    assert_equal "5 pm", Clock.hour(17, format: "12h")
    assert_equal "12 am", Clock.hour(24, format: "12h")
  end

  test "a span says a shared meridiem once" do
    assert_equal "5:20 – 6:50 pm", Clock.span(1040, 1130, format: "12h")
    assert_equal "10:30 pm – 12:30 am", Clock.span(1350, 1470, format: "12h")
    assert_equal "11:00 am – 1:00 pm", Clock.span(660, 780, format: "12h")
    assert_equal "10:00 pm – 12:00 am", Clock.span(1320, 1440, format: "12h")
  end

  test "an hour pair drops the first meridiem only when both share it" do
    assert_equal [ "2", "5 am" ], Clock.hour_pair(2, 5, format: "12h")
    assert_equal [ "11 am", "1 pm" ], Clock.hour_pair(11, 13, format: "12h")
    assert_equal [ "11 pm", "12 am" ], Clock.hour_pair(23, 24, format: "12h")
  end

  test "the chart axis every three hours" do
    assert_equal [ "12 am", "3 am", "6 am", "9 am", "12 pm", "3 pm", "6 pm", "9 pm" ],
                 Clock.hour_labels(format: "12h")
  end

  test "every screen reads 12-hour until the account can choose" do
    assert_equal "7:35 am", Clock.time(455)
  end
end
