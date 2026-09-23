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

  test "24-hour is padded, has no meridiem, and ends the day at 24:00" do
    assert_equal "00:00", Clock.time(0, format: "24h")
    assert_equal "07:35", Clock.time(455, format: "24h")
    assert_equal "12:00", Clock.time(720, format: "24h")
    assert_equal "23:59", Clock.time(1439, format: "24h")
    assert_equal "24:00", Clock.time(1440, format: "24h"), "exactly 1440 is the end of this day"
    assert_equal "01:00", Clock.time(1500, format: "24h")
    assert_equal "23:30", Clock.time(-30, format: "24h")
  end

  test "a 24-hour hour is a padded time, 24 included" do
    assert_equal "00:00", Clock.hour(0, format: "24h")
    assert_equal "02:00", Clock.hour(2, format: "24h")
    assert_equal "12:00", Clock.hour(12, format: "24h")
    assert_equal "17:00", Clock.hour(17, format: "24h")
    assert_equal "24:00", Clock.hour(24, format: "24h")
  end

  test "24-hour spans and pairs share nothing" do
    assert_equal "17:20 – 18:50", Clock.span(1040, 1130, format: "24h")
    assert_equal "22:30 – 00:30", Clock.span(1350, 1470, format: "24h")
    assert_equal "22:00 – 24:00", Clock.span(1320, 1440, format: "24h")
    assert_equal [ "02:00", "05:00" ], Clock.hour_pair(2, 5, format: "24h")
    assert_equal [ "23:00", "24:00" ], Clock.hour_pair(23, 24, format: "24h")
  end

  test "the 24-hour chart axis" do
    assert_equal [ "00:00", "03:00", "06:00", "09:00", "12:00", "15:00", "18:00", "21:00" ],
                 Clock.hour_labels(format: "24h")
  end

  test "the account's clock is the default, and no account is 12-hour" do
    assert_equal "7:35 am", Clock.time(455)

    Current.user = create_user(clock: "24h")
    assert_equal "07:35", Clock.time(455)
  ensure
    Current.reset
  end

  test "the Therapy picker offers every half hour, valued as stored" do
    twelve = Clock.options(format: "12h")
    assert_equal 48, twelve.length
    assert_equal [ "12:00 am", "00:00" ], twelve.first
    assert_equal [ "7:30 pm", "19:30" ], twelve.find { it.last == "19:30" }
    assert_equal [ "11:30 pm", "23:30" ], twelve.last

    assert_equal [ "19:30", "19:30" ], Clock.options(format: "24h").find { it.last == "19:30" }
  end

  test "a stored start off the half hour is an option, in its place in the day" do
    options = Clock.options(extra: [ "07:15", "07:30", nil, "7:15", "24:00" ], format: "12h")

    assert_equal 49, options.length, "one extra; the on-grid, blank and malformed ones add nothing"
    values = options.map(&:last)
    assert_equal values.sort, values
    assert_equal [ "7:15 am", "07:15" ], options[values.index("07:15")]
  end

  test "a stored start reads back as a minute of the day" do
    assert_equal 0, Clock.minute_of("00:00")
    assert_equal 450, Clock.minute_of("07:30")
    assert_equal 1439, Clock.minute_of("23:59")
  end

  # ---- a moment, with its day when it was not today (SPEC §7.2) ----------

  NOW = Time.utc(2026, 9, 23, 12, 30) # 14:30 in Oslo

  test "a moment today is the time alone" do
    at = Time.utc(2026, 9, 23, 12, 2)
    assert_equal "14:02", Clock.moment(at, now: NOW, zone: "Europe/Oslo", format: "24h")
    assert_equal "2:02 pm", Clock.moment(at, now: NOW, zone: "Europe/Oslo", format: "12h")
  end

  test "a moment on an earlier day this year leads with the date" do
    at = Time.utc(2026, 9, 22, 12, 2)
    assert_equal "22 Sep, 14:02", Clock.moment(at, now: NOW, zone: "Europe/Oslo", format: "24h")
    assert_equal "22 Sep, 2:02 pm", Clock.moment(at, now: NOW, zone: "Europe/Oslo", format: "12h")

    january = Time.utc(2026, 1, 30, 22, 0)
    february = Time.utc(2026, 2, 2, 9, 0)
    assert_equal "30 Jan, 23:00", Clock.moment(january, now: february, zone: "Europe/Oslo", format: "24h")
  end

  test "a moment in an earlier year says the year" do
    at = Time.utc(2025, 12, 31, 20, 15)
    now = Time.utc(2026, 1, 1, 9, 0)
    assert_equal "31 Dec 2025, 21:15", Clock.moment(at, now: now, zone: "Europe/Oslo", format: "24h")
    assert_equal "31 Dec 2025, 9:15 pm", Clock.moment(at, now: now, zone: "Europe/Oslo", format: "12h")
  end

  # 23:58 and 00:20 in Oslo are 21:58 and 22:20 UTC, one UTC date. The day has
  # to be the reader's, or the hour after their midnight says no date at all.
  test "today is the reader's own day, not UTC's" do
    at = Time.utc(2026, 9, 22, 21, 58)
    now = Time.utc(2026, 9, 22, 22, 20)

    assert_equal "22 Sep, 23:58", Clock.moment(at, now: now, zone: "Europe/Oslo", format: "24h")
    assert_equal "21:58", Clock.moment(at, now: now, zone: "UTC", format: "24h")
  end

  # The same rule the migration applied to existing accounts, in SQL.
  test "a new account is offered 24-hour in Europe and 12-hour anywhere else" do
    assert_equal "24h", Clock.guess("Europe/Oslo")
    assert_equal "24h", Clock.guess("Europe/London")
    assert_equal "12h", Clock.guess("America/Chicago")
    assert_equal "12h", Clock.guess("Asia/Tokyo")
    assert_equal "12h", Clock.guess("UTC")
    assert_equal "12h", Clock.guess(nil)
    assert_equal "12h", Clock.guess("")
    assert_equal "12h", Clock.guess("not a zone")
    assert_equal "12h", Clock.guess("europe/oslo"), "IANA names are case-sensitive; this is not one"
  end
end
