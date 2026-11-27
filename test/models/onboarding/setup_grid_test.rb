require "test_helper"

# The Diary assembling itself on the setup screen (SPEC §8.1): which days it
# draws, and what is true of each one. The rule this file exists to hold is the
# screen's own — a tile is never drawn with a number the account does not hold,
# and says "nothing here" only once the walk has looked.
class Onboarding::SetupGridTest < ActiveSupport::TestCase
  # A Friday. The fortnight begins on Saturday the 14th, five days after a Monday.
  NOW = Time.utc(2026, 11, 27, 15, 0)
  TODAY = Date.new(2026, 11, 27)

  # All the grid asks of an outcome is whether the door is open.
  Door = Struct.new(:enter) { def enter? = enter }

  setup do
    travel_to NOW
    @user = create_user(timezone: "UTC", source_mode: "sidecar", aid_app: nil, units: "mmol")
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    Current.user = @user
    Nightscout::Backfill.clear_progress
    Berry::Restore.clear_progress
  end

  teardown { travel_back }

  # ---- which days ----

  test "an account with something to import shows its last two weeks, Monday-aligned, today last" do
    grid = grid_for

    assert_equal (Date.new(2026, 11, 14)..TODAY).to_a, grid.tiles.map(&:date)
    assert_equal 5, grid.leading, "the 14th is a Saturday: five blanks under Mon to Fri"
    assert_equal [ "14 Nov", "15", "16" ], grid.tiles.first(3).map(&:label), "the first day names its month"
    assert grid.tiles.last.today?
    assert_equal 1, grid.tiles.count(&:today?)
    assert_equal %w[Mon Tue Wed Thu Fri Sat Sun], grid.weekdays
    assert grid.fortnight?
  end

  test "a month's first day names its month too" do
    travel_to Time.utc(2026, 12, 3, 15)

    assert_equal "1 Dec", grid_for.tiles.find { it.date == Date.new(2026, 12, 1) }.label
  end

  test "with nothing to import, it is this week: Monday to today, and the days before today are outside it" do
    @user.nightscout_connection.destroy
    @user.update!(source_mode: "default", aid_app: "trio")

    grid = grid_for

    assert_equal (Date.new(2026, 11, 23)..TODAY).to_a, grid.tiles.map(&:date)
    assert_equal 0, grid.leading
    assert_equal %i[out out out out waiting], grid.tiles.map(&:state)
    assert_not grid.fortnight?
  end

  test "on a Monday this week is today alone" do
    @user.nightscout_connection.destroy
    @user.update!(source_mode: "default", aid_app: "trio")

    travel_to Time.utc(2026, 11, 23, 9)

    grid = grid_for(now: Time.current)

    assert_equal [ Date.new(2026, 11, 23) ], grid.tiles.map(&:date)
    assert_equal [ :waiting ], grid.tiles.map(&:state)
  end

  test "this week keeps its shape when the first reading lands" do
    default_with_nothing_to_import
    stat_for(TODAY, readings: 1)
    GlucoseReading.import([ reading(NOW - 2.minutes, 122) ])

    grid = grid_for

    assert_not grid.fortnight?, "today's own readings are not history"
    assert_equal 5, grid.tiles.length
    assert_equal :filled, grid.tiles.last.state
  end

  test "days from before today bring the fortnight back, as a Trio's first connect does" do
    default_with_nothing_to_import
    stat_for(Date.new(2026, 11, 25))
    stat_for(TODAY, readings: 40)

    grid = grid_for

    assert grid.fortnight?
    assert_equal 14, grid.tiles.length
    assert_equal :filled, grid.tiles.find { it.date == Date.new(2026, 11, 25) }.state
    assert_equal :out, grid.tiles.find { it.date == Date.new(2026, 11, 24) }.state,
                 "nothing is coming for it, whatever the window"
  end

  test "a restore shows the fortnight, every day waiting until its days are added up" do
    default_with_nothing_to_import
    restoring("filing")

    grid = grid_for(restore: Berry::Restore.progress)

    assert_equal 14, grid.tiles.length
    assert_equal [ :waiting ], grid.tiles.map(&:state).uniq

    stat_for(Date.new(2026, 11, 20))
    again = grid_for(restore: Berry::Restore.progress)
    assert_equal :filled, again.tiles.find { it.date == Date.new(2026, 11, 20) }.state
    assert_equal :waiting, again.tiles.find { it.date == Date.new(2026, 11, 21) }.state, "the restore is not done"
  end

  test "a restore that has finished has nothing more coming: the days it did not hold are outside" do
    default_with_nothing_to_import
    restoring("finishing", state: "done")
    stat_for(Date.new(2026, 11, 20))

    grid = grid_for(restore: Berry::Restore.progress)

    assert_equal :filled, grid.tiles.find { it.date == Date.new(2026, 11, 20) }.state
    assert_equal :out, grid.tiles.find { it.date == Date.new(2026, 11, 21) }.state
    assert_equal :waiting, grid.tiles.last.state, "today may still hear from the app"
  end

  test "a restore that failed leaves its days waiting, for the screen to hold still over" do
    default_with_nothing_to_import
    Berry::Restore.fail!

    grid = grid_for(restore: Berry::Restore.progress)

    assert_equal [ :waiting ], grid.tiles.map(&:state).uniq
  end

  # ---- what is true of each day ----

  test "a day with data is filled whatever else is true" do
    stat_for(Date.new(2026, 11, 20))

    grid = grid_for(backfill: nil)

    assert_equal :filled, grid.tiles.find { it.date == Date.new(2026, 11, 20) }.state
    assert_equal :waiting, grid.tiles.find { it.date == Date.new(2026, 11, 19) }.state, "the walk has not asked yet"
  end

  test "a day row with no readings in it is not data" do
    DayStat.create!(day: Date.new(2026, 11, 20), readings_count: 0, expected_count: 288,
                    range_low_mgdl: 70.0, range_high_mgdl: 180.0)

    assert_equal :waiting, grid_for.tiles.find { it.date == Date.new(2026, 11, 20) }.state
  end

  test "an import that has not been heard from reaches nothing" do
    assert_equal [ :waiting ], grid_for(backfill: nil).tiles.map(&:state).uniq
    assert_equal [ :waiting ], grid_for(backfill: backfill("running", 0)).tiles.map(&:state).uniq
  end

  test "a walk that has asked for a week has reached seven days" do
    grid = grid_for(backfill: backfill("running", 7, target: 14))

    assert_equal (Date.new(2026, 11, 21)..TODAY).to_a, grid.tiles.select { it.state == :empty }.map(&:date)
    assert_equal [ :waiting ], grid.tiles.reject { it.state == :empty }.map(&:state).uniq
  end

  test "a walk that has asked for a fortnight has reached all fourteen" do
    grid = grid_for(backfill: backfill("running", 14, target: 90))

    assert_equal [ :empty ], grid.tiles.map(&:state).uniq
  end

  test "a finished walk has reached every day, and a day with nothing is empty" do
    stat_for(Date.new(2026, 11, 20))

    grid = grid_for(backfill: backfill("done", 14))

    assert_equal 1, grid.tiles.count(&:filled?)
    assert_equal 13, grid.tiles.count { it.state == :empty }
  end

  test "the edge of the walk is exact at local midnight" do
    # Thirty seconds after midnight, a week asked for: the edge is the 21st at
    # 00:00:30, inside the 21st and past the 20th.
    travel_to Time.utc(2026, 11, 27, 0, 0, 30)
    assert_equal Date.new(2026, 11, 21), oldest_reached(backfill("running", 7))

    # On the stroke of it the edge *is* the 21st's first moment, which is the
    # 20th's last: the 20th ends exactly there and is not inside it.
    travel_to Time.utc(2026, 11, 27, 0, 0, 0)
    assert_equal Date.new(2026, 11, 21), oldest_reached(backfill("running", 7))

    # A minute before the day ends the edge is still inside the 21st.
    travel_to Time.utc(2026, 11, 27, 23, 59)
    assert_equal Date.new(2026, 11, 21), oldest_reached(backfill("running", 7))
  end

  test "the edge is in the person's own days, a day ahead of UTC" do
    @user.update!(timezone: "Pacific/Auckland")
    Current.user = @user.reload

    # Still the 27th in UTC; already the 28th in Auckland (UTC+13 in summer).
    travel_to Time.utc(2026, 11, 27, 23, 0)
    assert_equal Date.new(2026, 11, 28), Current.today

    grid = grid_for(backfill: backfill("running", 7), now: Time.current)

    assert_equal Date.new(2026, 11, 28), grid.tiles.last.date
    assert_equal Date.new(2026, 11, 22), grid.tiles.select { it.state == :empty }.map(&:date).min,
                 "seven of Auckland's days, not seven of UTC's"
    assert_equal 7, grid.tiles.count { it.state == :empty }
  end

  test "the edge is in the person's own days, a day behind UTC" do
    @user.update!(timezone: "America/Los_Angeles")
    Current.user = @user.reload

    # 01:00 on the 27th in UTC is still the evening of the 26th in Los Angeles.
    travel_to Time.utc(2026, 11, 27, 1, 0)
    assert_equal Date.new(2026, 11, 26), Current.today

    grid = grid_for(backfill: backfill("running", 7), now: Time.current)

    assert_equal Date.new(2026, 11, 20), grid.tiles.select { it.state == :empty }.map(&:date).min
    assert_equal 7, grid.tiles.count { it.state == :empty }
  end

  test "across the night the clocks went back, the days are counted on the wall's own midnights" do
    @user.update!(timezone: "Europe/Oslo")
    Current.user = @user.reload

    # Summer time ended on Sunday the 25th, a day of 25 hours.
    travel_to Time.utc(2026, 10, 26, 11, 0)
    assert_equal 1500, Current.zones.minutes(Date.new(2026, 10, 25))
    assert_equal Date.new(2026, 10, 24), oldest_reached(backfill("running", 3)), "the 24th, the 25th and the 26th"

    # Half past midnight on the 26th, two days asked: the edge is a day back,
    # which is half past one in the morning of the 25th — a day that is 25 hours long.
    travel_to Time.utc(2026, 10, 25, 23, 30)
    assert_equal Date.new(2026, 10, 26), Current.today
    assert_equal Date.new(2026, 10, 25), oldest_reached(backfill("running", 2))
  end

  test "across the night the clocks went forward a day is not lost" do
    @user.update!(timezone: "Europe/Oslo")
    Current.user = @user.reload

    # Summer time began on Sunday 29 March 2026, a day of 23 hours. Half past
    # midnight on the 30th, a week asked for.
    travel_to Time.utc(2026, 3, 29, 22, 30)
    assert_equal Date.new(2026, 3, 30), Current.today
    assert_equal 1380, Current.zones.minutes(Date.new(2026, 3, 29))

    grid = grid_for(backfill: backfill("running", 7), now: Time.current)

    # The walk counts its days off in hours (`finish - covered.days`, on a UTC
    # clock), and the stretch from the 23rd to here is an hour short on this
    # wall. Six days back from half past midnight on the 30th is therefore half
    # past eleven at night on the 23rd, not half past midnight on the 24th: the
    # edge is *inside* the 23rd, which is reached, with thirty minutes of it
    # asked for. Eight dates for seven days, the extra one being the date the
    # edge is inside; it turns `filled` if the next window brings it anything.
    reached = grid.tiles.select { it.state == :empty }.map(&:date)
    assert_equal (Date.new(2026, 3, 23)..Date.new(2026, 3, 30)).to_a, reached
  end

  # ---- the door ----

  test "when the door opens no day is left waiting: every day without data is empty" do
    stat_for(Date.new(2026, 11, 24))

    grid = grid_for(enter: true, backfill: backfill("running", 14, target: 90))

    assert_empty grid.tiles.select { it.state == :waiting }
    assert_equal 1, grid.tiles.count(&:filled?)
    assert_equal 13, grid.tiles.count { it.state == :empty }
  end

  test "the door opens with a walk that has asked for nothing past one window, and still leaves no ghost" do
    grid = grid_for(enter: true, backfill: backfill("running", 7, target: 14))

    assert_empty grid.tiles.select { it.state == :waiting }
  end

  test "a Trio that has been heard from and sent no reading: today is an empty outline, not a ghost" do
    default_with_nothing_to_import
    UploadCredential.mint!(claimed: true).first.saw_upload!(device: "Trio")

    grid = grid_for(enter: true)

    assert_equal %i[out out out out empty], grid.tiles.map(&:state)
    assert_empty grid.tiles.select(&:filled?)
  end

  # ---- what a tile says ----

  test "a finished day says its time in range, coloured by the side it was off on" do
    stat_for(Date.new(2026, 11, 20), target: 84.0, low: 4.0, high: 12.0)
    stat_for(Date.new(2026, 11, 21), target: 52.0, low: 40.0, high: 8.0)
    stat_for(Date.new(2026, 11, 22), target: 55.0, low: 5.0, high: 40.0)

    tiles = grid_for(backfill: backfill("done", 14)).tiles.index_by(&:date)

    assert_equal [ "84%", nil, nil ], tiles[Date.new(2026, 11, 20)].then { [ it.pct, it.note, it.side ] }
    assert_equal :low, tiles[Date.new(2026, 11, 21)].side
    assert_equal :high, tiles[Date.new(2026, 11, 22)].side
    assert_equal 3, tiles[Date.new(2026, 11, 20)].segments.length
  end

  test "a tile is the Diary's cell: the same words and the same bar for the same day" do
    stat = stat_for(Date.new(2026, 11, 21), target: 61.0, low: 12.0, high: 27.0, gap_minutes: 180)
    cell = Diary::DayCell.new(date: stat.day, stat: stat, today: TODAY, first_in_window: false)

    tile = grid_for(backfill: backfill("done", 14)).tiles.find { it.date == stat.day }

    assert_equal cell.tir_label, tile.pct
    assert_equal cell.bar_segments, tile.segments
    assert_equal cell.date_label, tile.label
  end

  test "today with plenty of readings is the Diary's own: a percentage so far, and a bar" do
    stat_for(TODAY, readings: 90, target: 91.0, low: 3.0, high: 6.0)

    tile = grid_for(backfill: backfill("running", 7)).tiles.last

    assert_equal [ :filled, "91%", "so far" ], [ tile.state, tile.pct, tile.note ]
    assert_includes tile.segments.map(&:last), "transparent", "the part of the day still to come"
  end

  test "today with only a few readings says the newest one and draws no bar" do
    stat_for(TODAY, readings: 3)
    GlucoseReading.import([ reading(NOW - 12.minutes, 104), reading(NOW - 7.minutes, 119), reading(NOW - 2.minutes, 122) ])

    tile = grid_for(backfill: backfill("running", 7)).tiles.last

    assert_equal [ :filled, "6.8", "now", [] ], [ tile.state, tile.pct, tile.note, tile.segments ]
  end

  test "the newest reading comes in the person's own units" do
    @user.update!(units: "mgdl")
    stat_for(TODAY, readings: 2)
    GlucoseReading.import([ reading(NOW - 7.minutes, 119), reading(NOW - 2.minutes, 122) ])

    tile = grid_for(backfill: backfill("running", 7), units: "mgdl").tiles.last

    assert_equal [ "122", "now" ], [ tile.pct, tile.note ]
  end

  test "the twelfth reading is where today turns into a percentage" do
    stat_for(TODAY, readings: Onboarding::SetupGrid::ENOUGH_FOR_A_PERCENTAGE - 1, target: 75.0, low: 5.0, high: 20.0)
    GlucoseReading.import([ reading(NOW - 2.minutes, 122) ])
    assert_equal "now", grid_for.tiles.last.note

    DayStat.find_by!(day: TODAY).update!(readings_count: Onboarding::SetupGrid::ENOUGH_FOR_A_PERCENTAGE)
    assert_equal "so far", grid_for.tiles.last.note
  end

  test "the newest reading is one query, and only when today is thin" do
    stat_for(TODAY, readings: 2)
    GlucoseReading.import([ reading(NOW - 2.minutes, 122) ])

    assert_equal 1, reading_queries { grid_for }

    DayStat.find_by!(day: TODAY).update!(readings_count: 200)
    assert_equal 0, reading_queries { grid_for }, "a day with plenty of readings reads none"

    DayStat.find_by!(day: TODAY).destroy
    assert_equal 0, reading_queries { grid_for }, "and neither does one with none"
  end

  test "a thin day whose readings cannot be found falls back to the Diary's words" do
    stat_for(TODAY, readings: 2, target: 100.0, low: 0.0, high: 0.0)

    tile = grid_for.tiles.last

    assert_equal [ "100%", "so far" ], [ tile.pct, tile.note ]
  end

  test "a day without data has nothing to say" do
    tile = grid_for(backfill: backfill("done", 14)).tiles.first

    assert_equal [ :empty, nil, nil, nil, [] ], [ tile.state, tile.pct, tile.note, tile.side, tile.segments ]
  end

  private

  def grid_for(enter: false, backfill: Nightscout::Backfill.progress, restore: nil, now: NOW, units: @user.units)
    Onboarding::SetupGrid.new(user: @user.reload, outcome: Door.new(enter), backfill: backfill, restore: restore,
                              now: now, today: Current.today, zones: Current.zones, units: units)
  end

  def backfill(state, days, target: 14)
    { state: state, days: days, target: target, updated_at: NOW }
  end

  def oldest_reached(progress)
    grid_for(backfill: progress, now: Time.current).tiles.select { it.state == :empty }.map(&:date).min
  end

  def default_with_nothing_to_import
    @user.nightscout_connection.destroy
    @user.update!(source_mode: "default", aid_app: "trio")
  end

  def restoring(phase, state: "running")
    Rails.cache.write(Berry::Restore::PROGRESS_KEY,
                      { state: state, phase: phase, done: 0, total: 0, at: Time.current.to_f })
  end

  def stat_for(date, readings: 288, target: 80.0, low: 6.0, high: 14.0, gap_minutes: 0)
    DayStat.create!(day: date, readings_count: readings, expected_count: 288, avg_mgdl: 120.0,
                    pct_vlow: 0.0, pct_low: low, pct_target: target, pct_high: high, pct_vhigh: 0.0,
                    sensor_pct: 100.0, gap_minutes: gap_minutes, range_low_mgdl: 70.0, range_high_mgdl: 180.0)
  end

  def reading(at, mgdl)
    { measured_at: at, value_mgdl: mgdl, source_uid: "r-#{at.to_i}", day: TODAY }
  end

  def reading_queries
    count = 0
    counter = ->(*, payload) { count += 1 if payload[:sql].match?(/FROM "glucose_readings"/) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end
end
