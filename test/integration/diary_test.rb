require "test_helper"

class DiaryTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
  end

  def seed_day(date, values, bolus: 6.0, basal: 12.0, tags: [])
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import(values.each_with_index.map { |value, i|
      { measured_at: midnight + (i * 5).minutes, value_mgdl: value,
        source_uid: "#{date}-#{i}", day: date }
    })
    Treatment.import([
      { occurred_at: midnight + 8.hours, day: date, kind: "bolus", insulin: bolus,
        source_uid: "#{date}-b" },
      { occurred_at: midnight, day: date, kind: "temp_basal", rate: basal / 24.0,
        duration_min: 1440.0, automatic: true, source_uid: "#{date}-tb" }
    ])
    tags.each { DayTag.create!(tag: Tag.find_by!(name: it), day: date) }
    DayStat.recompute(date, user: @user)
  end

  test "the calendar shows one cell per day of the window" do
    today = Current.today
    (0..13).each { |back| seed_day(today - back, Array.new(20) { 120 }) }

    get diary_path

    assert_response :success
    assert_select ".calendar--desktop .day-cell:not(.day-cell--filler)", 14
    assert_select ".calendar__head", 7
    assert_select ".tabs a[aria-current=page]", text: "Diary"
  end

  test "leading fillers push the first day under its own weekday" do
    monday = Date.new(2026, 8, 3) # a Monday
    travel_to monday.in_time_zone("UTC").end_of_day do
      seed_day(monday, [ 120 ])

      get diary_path(length: 14, start: monday.iso8601)

      assert_response :success
      assert_select ".calendar--desktop .day-cell--filler", 0
    end

    wednesday = Date.new(2026, 8, 5)
    travel_to wednesday.in_time_zone("UTC").end_of_day do
      seed_day(wednesday, [ 120 ])

      get diary_path(length: 14, start: wednesday.iso8601)

      assert_select ".calendar--desktop .day-cell--filler", 2
    end
  end

  test "an off-target day is coloured by the side it spent more time on" do
    today = Current.today
    seed_day(today - 1, Array.new(10) { 300 })  # runs high
    seed_day(today - 2, Array.new(10) { 60 })   # runs low

    get diary_path

    assert_select ".day-cell__tir--off.tir--high"
    assert_select ".day-cell__tir--off.tir--low"
  end

  test "a day in range is not shouted about" do
    seed_day(Current.today - 1, Array.new(10) { 120 })

    get diary_path

    assert_select ".day-cell__tir--off", 0
  end

  test "today reads as so far, and its bar leaves the rest of the day blank" do
    travel_to Time.utc(2026, 8, 19, 6) do
      seed_day(Date.new(2026, 8, 19), Array.new(10) { 120 })

      get diary_path

      assert_select ".day-cell--today .day-cell__tir span", text: "so far"
      # a quarter of the day gone means three quarters of the bar is transparent
      assert_select ".day-cell--today rect[fill=transparent]"
    end
  end

  test "each cell carries its own stats card" do
    seed_day(Current.today - 1, [ 40, 120, 120, 300 ], bolus: 7.5)

    get diary_path

    assert_select ".day-tip__title", text: /\w+day \d+ \w+/
    assert_select ".day-tip__row b", text: "50.0%"
    assert_select ".day-tip__row b", text: "7.5 U"
    assert_select ".day-tip__cta span", text: "Click to zoom in"
  end

  test "tags show on the cell they belong to" do
    seed_day(Current.today - 1, [ 120 ], tags: [ "Sick", "Travel" ])

    get diary_path

    assert_select ".day-cell__tags .tag-chip span", text: "Sick"
    assert_select ".day-cell__tags .tag-chip span", text: "Travel"
  end

  test "days with no data render as an em dash rather than a zero" do
    seed_day(Current.today - 1, [ 120 ])

    get diary_path

    assert_select ".day-cell--empty .day-cell__tir", text: /—/
  end

  test "the period control steps the window by its own length" do
    # One day older than the window, or there is nowhere to step back to and
    # the arrow is greyed rather than linked.
    seed_day(Current.today - 40, Array.new(20) { 120 })

    get diary_path(length: 14)

    assert_response :success
    assert_select "a[rel=prev][href*='start=#{(Current.today - 27).iso8601}']"
    assert_select "a[rel=next]", 0
    assert_select "a", text: "Today", count: 0
  end

  test "a window in the past offers a way back to today" do
    get diary_path(length: 14, start: (Current.today - 60).iso8601)

    assert_select "a", text: "Today"
    assert_select "a[rel=next]"
  end

  # The step forward from one page back lands on today, and the window it lands
  # on names no start date at all. `default_url_options` carries the current
  # window onto every link, so a link that only *omits* `start` inherits the one
  # it is stepping away from and points at the page it is already on.
  test "the step forward into the present drops the start date it came from" do
    get diary_path(length: 14, start: (Current.today - 27).iso8601)

    assert_select "a[rel=next]" do |links|
      assert_equal "/?length=14", links.first[:href]
    end
  end

  test "the phone grid draws a ring per day and an orange dot for tags" do
    seed_day(Current.today - 1, Array.new(10) { 120 }, tags: [ "Sick" ])

    get diary_path

    assert_select ".calendar-phone .day-dot"
    assert_select ".calendar-phone .day-dot--tagged"
    assert_select ".calendar-phone circle.ring--target"
  end

  # Drawn by the server so a cold load plays from the first paint; the
  # controller takes it away again when a grid replaces another (SPEC §8.2).
  test "the phone grid is drawn arriving, with the controller that decides when it plays" do
    seed_day(Current.today - 1, Array.new(10) { 120 })

    get diary_path

    assert_select ".calendar-phone.is-arriving[data-controller~='diary-arrive']"
  end

  # The arrow back from a day asks for it by date. A day the window does not hold
  # (stepped to past the window's edge, or an address kept from a window since
  # moved on from) is a request that cannot be answered here, and gets the usual
  # choice instead of a card that says nothing.
  test "a day outside the window gets the newest day, not an empty card" do
    newest = Current.today - 1
    seed_day(newest, Array.new(10) { 120 })
    seed_day(Current.today - 3, Array.new(10) { 120 })

    get diary_path(selected: (Current.today - 200).iso8601)

    assert_select ".day-dot[aria-current=true]", 1
    assert_select ".day-dot[aria-current=true][id=?]", "day-dot-#{newest.iso8601}"
    assert_select ".day-detail .empty-note", 0
    assert_select ".day-detail a", text: "Open this day"
  end

  test "the phone detail card follows the tapped day" do
    date = Current.today - 3
    seed_day(date, Array.new(10) { 120 }, bolus: 4.5)

    get diary_path(selected: date.iso8601)

    assert_select ".day-detail__head span", text: /#{date.day}/
    assert_select ".day-detail__row b", text: "4.5 U"
    assert_select ".day-detail a", text: "Open this day"
  end

  test "the rail sums the window and hides automated when nothing knows it" do
    (0..13).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path

    assert_select ".rail-tile__label", text: "Time in range", count: 0 # it is a heading, not a label
    assert_select ".rail-tile--tir .rail-tile__big b", text: "100"
    assert_select ".rail-tile__label", text: "Time in automated"

    Treatment.temp_basals.update_all(automatic: false)
    DayStat.all.each { DayStat.recompute(it.day, user: @user) }

    get diary_path
    assert_select ".rail-tile__label", text: "Time in automated", count: 0
  end

  test "the diary reads day_stats and never touches raw readings" do
    (0..13).each { |back| seed_day(Current.today - back, Array.new(50) { 120 }) }

    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] if payload[:name].to_s.exclude?("SCHEMA")
    end
    get diary_path
    ActiveSupport::Notifications.unsubscribe(subscription)

    assert_response :success
    rows_read = queries.grep(/FROM "glucose_readings"/).grep_v(HEADER_FRESHNESS_QUERIES)
    assert_empty rows_read, "the diary must read day_stats, not raw readings"
  end

  test "the diary is never stored by the browser, but revalidates cheaply" do
    seed_day(Current.today - 1, [ 120 ])

    get diary_path

    assert_response :success
    assert_match(/must-revalidate/, response.headers["Cache-Control"])
    assert_no_match(/max-age=[1-9]/, response.headers["Cache-Control"])
    etag = response.headers["ETag"]
    assert etag.present?

    get diary_path, headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :not_modified
  end

  test "the diary tells you when the first import is still running" do
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 7, target: 14 })

    get diary_path

    assert_select ".empty-panel .page-title", text: "Bringing your history across."
    assert_select ".meta", text: "7 of 14 days so far."
  end

  # The walk stopped because Nightscout did not answer, and a try is queued.
  # The empty diary has a panel for a walk and one for nothing; this is the
  # first, because the walk is not over, and it says what is happening.
  test "an import waiting to try again is still the progress panel, and says why it is quiet" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "unreachable",
                                        last_error: "That address didn't answer.")
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "waiting", days: 7, target: 14, resume_at: 5.minutes.from_now })

    get diary_path

    assert_select ".empty-panel .page-title", text: "Bringing your history across."
    assert_select ".meta", text: "7 of 14 days so far."
    assert_select ".meta", text: "Your Nightscout did not answer. Diaberry will try again on its own."
    assert_select ".meta", text: /It keeps going without you/, count: 0
    assert_select ".empty-panel", text: /Check again/, count: 0
    assert_select ".empty-panel form[action^=?] button", try_now_nightscout_connection_path, text: "Try now"
  end

  test "an import that is moving has no Try now to press" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "running", days: 7, target: 14 })

    get diary_path

    assert_select ".meta", text: "You can leave this page. It keeps going without you."
    assert_select ".empty-panel button", text: "Try now", count: 0
  end

  # While it waits, the live sync may have got through and left the connection
  # "ok"; the first day on the diary is still the one the walk has reached.
  test "an import waiting to try again never claims a start date" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "waiting", days: 7, target: 90, resume_at: 5.minutes.from_now })
    (0..5).each { |back| seed_day(Current.today - 20 - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (Current.today - 60).iso8601)

    assert_no_match(/Your diary starts on/, response.body)
  end

  # "Everything I have" has no total to count towards, so the line counts up.
  test "an import of everything counts up rather than towards a total" do
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 700, target: Nightscout::Backfill::EVERYTHING })

    get diary_path

    assert_select ".meta", text: "700 days so far."
    assert_select ".meta", text: /#{Nightscout::Backfill::EVERYTHING}/, count: 0
    # No bar either: measured against ten years it would sit near zero for
    # hours and read as broken.
    assert_select ".empty-panel .bar", count: 0
  end

  # Changed with the Therapy sheet (SPEC §8.11): the tab used to exist for
  # everyone and say "Nothing here yet." It now exists only once an AID app is
  # known, because the sheet is of *that app's* settings and Sidecar mode never
  # learns which app is behind the Nightscout it reads. This user has none.
  test "the Therapy tab is absent until an AID app is known" do
    get diary_path

    assert_select ".tabs a", text: "Therapy", count: 0
    assert_select ".tabs a", 4

    @user.update!(source_mode: "default", aid_app: "trio")
    get diary_path

    assert_select ".tabs a", text: "Therapy"

    get therapy_path

    assert_select ".tabs a[aria-current=page]", text: "Therapy"
    assert_select ".page-title", text: "How my Trio is set up right now"
  end

  # Tapping the tab you are already on reloaded and jumped the page, and there
  # is nothing that tap could mean — so the current tab is not a link
  # (2026-09-10).
  test "the current tab is not a link" do
    get diary_path

    assert_select ".tabs a[aria-current=page]:not([href])", text: "Diary"
    assert_select ".tabs a[href]", text: "Diary", count: 0
    assert_select ".tabs a[href]", text: "Patterns"
  end

  test "the Default-mode empty diary names the app" do
    UploadCredential.mint!(claimed: true)
    @user.update!(source_mode: "default", aid_app: "trio")

    get diary_path

    assert_select ".empty-panel .page-title", text: "Nothing here yet."
    assert_select ".empty-panel .meta", text: "Trio sends a reading every few minutes."
    assert_no_match(/Nightscout/, response.body)
  end

  test "an empty nightscout source says come back after fourteen days" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok", empty_source: true)

    get diary_path

    assert_select ".meta", text: /Come back after 14 days\. Nightscout needs a little history/
  end

  # Paging back past the start of the history used to land on the first-run
  # panel — "Trio sends a reading every few minutes" over a fortnight that
  # predates the account, which reads as "wait and it will fill in" when
  # nothing is coming (2026-09-12).
  test "a period before the diary begins names the first day rather than promising readings" do
    UploadCredential.mint!(claimed: true)
    @user.update!(source_mode: "default", aid_app: "trio")
    first = Current.today - 13
    (0..13).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (first - 14).iso8601)

    assert_select ".empty-panel .page-title", text: "Nothing in this period."
    assert_select ".empty-panel .meta",
                  text: /Your diary starts on #{I18n.l(first, format: "%-d %B %Y")}/
    assert_select ".empty-panel a[href*=?]", "start=#{first.iso8601}", text: "Go to your first day"
    # And the way home, in the green that says it is the one to press. Its href
    # names no start date at all: `default_url_options` carries the current
    # window onto every link, so a link that only omits `start` inherits the one
    # it is stepping away from and points back at the empty page.
    assert_select ".empty-panel a.pill--primary", text: "Go to today"
    home = css_select(".empty-panel a.pill--primary").first["href"]
    assert_no_match(/start=/, home)
    assert_no_match(/sends a reading every few minutes/, response.body)
    assert_no_match(/Open your profile/, response.body)
  end

  # The mirror: someone who stopped uploading in the spring, paging around the
  # summer. "Your diary starts on" would be true and useless.
  test "a period after the last reading names the last day" do
    last = Current.today - 50
    (0..9).each { |back| seed_day(last - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (Current.today - 30).iso8601)

    assert_select ".empty-panel .page-title", text: "Nothing in this period."
    assert_select ".empty-panel .meta",
                  text: /Your last reading was on #{I18n.l(last, format: "%-d %B %Y")}/
    assert_select ".empty-panel a", text: "Go to your last day"
    assert_select ".empty-panel a.pill--primary", text: "Go to today"
  end

  # A hole with history on both sides is neither, and saying so is the whole
  # answer: the days that are missing are missing, not late.
  test "a hole in the middle says there are readings on both sides of it" do
    (0..5).each { |back| seed_day(Current.today - 60 - back, Array.new(20) { 120 }) }
    (0..5).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (Current.today - 40).iso8601)

    assert_select ".empty-panel .page-title", text: "Nothing in this period."
    assert_select ".empty-panel .meta", text: /readings before and after it, but none in it/
    assert_select ".empty-panel a.pill--primary", text: "Go to today"
  end

  # An empty window that runs up to today is a CGM that stopped this week, not
  # a fact about history. That has a live answer, and it keeps it.
  test "an empty current period still shows the connection's own status line" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    (0..5).each { |back| seed_day(Current.today - 60 - back, Array.new(20) { 120 }) }

    get diary_path

    assert_select ".empty-panel .meta", text: /No readings landed for this period/
    assert_no_match(/Your last reading was on/, response.body)
    assert_select ".empty-panel", text: /Check again/
  end

  # A walk that died halfway has a first day that is an accident of where it
  # stopped. The panel does not get to call that the start of the diary.
  test "a failed import never claims a start date" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "unreachable",
                                        last_error: "That address didn't answer.")
    (0..5).each { |back| seed_day(Current.today - 20 - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (Current.today - 60).iso8601)

    assert_no_match(/Your diary starts on/, response.body)
    assert_select ".empty-panel .meta", text: /That address didn't answer/
  end

  # Someone two weeks into looping could walk back through a year of empty
  # grids one fortnight at a time, and every one of them said a reading was
  # coming. The arrow that leads nowhere is dead (2026-09-12).
  test "the back arrow is dead when there is no day older than the window" do
    (0..13).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path(length: 14)

    assert_select "a[rel=prev]", 0
    assert_select ".period__step[aria-disabled=true] svg path[d^=?]", "M10 3.2", 1, "a drawn chevron pointing back"
  end

  # A day older than the window, even by one, and it is live again.
  test "the back arrow wakes for a single older day" do
    (0..13).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }
    seed_day(Current.today - 14, Array.new(20) { 120 })

    get diary_path(length: 14)

    assert_select "a[rel=prev]"
    assert_select ".period__step[aria-disabled=true]", 0
  end

  # A hole is not the end of the history. Greying against the *previous page*
  # alone would strand every day on the far side of a gap.
  test "the back arrow stays live across a hole" do
    (0..5).each { |back| seed_day(Current.today - 60 - back, Array.new(20) { 120 }) }
    (0..5).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (Current.today - 40).iso8601)

    assert_select "a[rel=prev]"
  end

  # And while the walk is still running, every empty window is the progress
  # panel — including one paged back to where the walk has not reached yet.
  test "an import in flight owns the paged-back window too" do
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 140, target: Nightscout::Backfill::EVERYTHING })
    (0..5).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path(length: 14, start: (Current.today - 60).iso8601)

    assert_select ".empty-panel .page-title", text: "Bringing your history across."
    assert_no_match(/Your diary starts on/, response.body)
  end
  # A rounded rect inside a viewBox stretched by preserveAspectRatio="none" gets
  # its radius stretched too, which turns every pill cap into a long ellipse.
  # The shape belongs to CSS; the SVG only carries widths.
  test "bars take their pill shape from CSS, never from an SVG radius" do
    seed_day(Current.today, Array.new(20) { 120 })
    get diary_path

    assert_select ".bar > svg.bar-svg", minimum: 2, message: "every bar is wrapped"
    assert_select "svg.bar-svg rect[rx]", 0
    assert_select "svg.bar-svg [clip-path]", 0
  end

  test "a Time in range row draws its fill with a cap that cannot be stretched" do
    seed_day(Current.today, Array.new(20) { 120 })
    get diary_path

    assert_select ".tir-row__track > svg.bar-svg", 5
    assert_select ".tir-row__track line[vector-effect=?][stroke-linecap=?]",
                  "non-scaling-stroke", "round", minimum: 1
  end

  # One chevron for both directions: the ▾/▴ pair it replaced renders at two
  # different sizes in the vendored font, so the tile changed weight as well as
  # direction when it opened.
  test "the Time in range caret is the same chevron the rest of the app turns" do
    get diary_path

    assert_select ".rail-tile__caret svg path[d=?]", "M1 1l4.5 4.5L10 1"
    assert_select ".rail-tile__caret", text: /[▾▴]/, count: 0
  end

  # The closed tile is the height of the one face in it. The breakdown is
  # rendered but `hidden` — in the flow it would be handed the slack the rail
  # gives this tile, and the card would end in white.
  test "the closed Time in range tile has only its own face in the flow" do
    seed_day(Current.today, Array.new(20) { 120 })
    get diary_path

    assert_select ".rail-tile--tir.is-open", 0
    assert_select ".rail-tile__toggle[aria-expanded=false]"
    assert_select ".rail-tile__panels > .rail-tile__body", 2
    assert_select ".rail-tile__body--collapsed[hidden]", 0
    assert_select ".rail-tile__body--expanded[hidden]", 1
  end

  # The + adds a *second* tag, so an untagged day has none — it is shown
  # only on a day already carrying one.
  test "only a tagged day carries the + and its picker" do
    today = Current.today
    seed_day(today, Array.new(20) { 120 })
    seed_day(today - 1, Array.new(20) { 120 }, tags: [ "Sick" ])

    get diary_path

    assert_select "##{"day-cell-#{today.iso8601}"} .day-cell__tag-button", 0
    assert_select "##{"day-cell-#{today.iso8601}"} .popover", 0
    assert_select "##{"day-cell-#{(today - 1).iso8601}"} .day-cell__tag-button", 1
    assert_select "##{"day-cell-#{(today - 1).iso8601}"} .popover", 1
  end
  # Opening the period dialog re-renders the page behind it. The grid fading in
  # under a dialog you have not answered yet reads as though something changed.
  test "the calendar does not re-animate behind the period dialog" do
    (0..13).each { |back| seed_day(Current.today - back, Array.new(20) { 120 }) }

    get diary_path
    assert_select ".day-cell--quiet", 0

    get diary_path(period: 1)
    assert_select ".calendar--desktop .day-cell:not(.day-cell--filler)", 14
    assert_select ".day-cell--quiet", 14
  end
end
