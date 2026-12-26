require "test_helper"

class PatternsTest < ActionDispatch::IntegrationTest
  TODAY = Date.new(2026, 8, 21) # a Friday

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def seed(dates, shape, treatments: {})
    dates.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import(shape.map { |minute, value|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      Array(treatments[date]).each_with_index do |dose, index|
        Treatment.import([ { occurred_at: midnight + dose[:minute].minutes, day: date,
                             kind: dose[:kind] || "bolus", insulin: dose[:units],
                             carbs: dose[:carbs], source_uid: "t-#{date}-#{index}" } ])
      end
      DayStat.recompute(date, user: @user)
    end
  end

  def flat(value, every: 30) = (0...1440).step(every).to_h { [ it, value ] }
  def days_back(count) = (0...count).map { TODAY - it }

  test "the page shows every section" do
    seed(days_back(14), flat(120))
    DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: TODAY - 2)

    get patterns_path

    assert_response :success
    assert_select ".tabs a[aria-current=page]", text: "Patterns"
    assert_select ".patterns-panel .pattern"
    assert_select ".section-rule span", text: "Your day, in four parts"
    assert_select ".part-tile", 4
    assert_select ".section-rule span", text: "Your week"
    assert_select ".week .week__track", 7
    assert_select ".section-rule span", text: "What your tags explain"
    assert_select ".section-rule span", text: "Hour by hour"
    assert_select ".hour-chart .chart"
    assert_select ".hour-chart .chart-hint", text: "Drag across the chart to read a time."
  end

  test "the four parts of the day are named with their hours" do
    # afternoons run high, everything else in range
    shape = flat(120).merge((11 * 60...17 * 60).step(30).to_h { [ it, 260 ] })
    seed(days_back(14), shape)

    get patterns_path

    assert_equal [ "Night", "Morning", "Afternoon", "Evening" ],
                 css_select(".part-tile__label").map { it.text.strip }
    assert_equal [ "12 am – 6 am", "6 am – 11 am", "11 am – 5 pm", "5 pm – 12 am" ],
                 css_select(".part-tile__hours").map { it.text.strip }
    assert_select ".part-tile--off .part-tile__note", text: "runs high"
    assert_select ".part-tile__note", text: "mostly in range", minimum: 2
  end

  # The same page on the 24-hour clock (SPEC §4.9): the tiles, a rule title,
  # and the value the hour-by-hour card is written with.
  test "a 24-hour account reads Patterns on the 24-hour clock" do
    @user.update!(clock: "24h")
    shape = flat(120).merge((11 * 60...17 * 60).step(30).to_h { [ it, 260 ] })
    seed(days_back(14), shape)

    get patterns_path

    assert_select ".part-tile__hours", text: "11:00 – 17:00"
    assert_select ".part-tile__hours", text: "17:00 – 24:00"
    assert_select ".pattern__title", text: "14 of 14 afternoons ran above range, 11:00 to 17:00."
    assert_select "[data-controller~=hour-tooltip][data-hour-tooltip-clock-value=?]", "24h"
  end

  test "adding a trip turns the Patterns etag over" do
    seed(days_back(14), flat(120))
    get patterns_path

    get patterns_path
    etag = response.headers["ETag"]
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    ZonePeriod.create!(kind: "trip", zone: "Asia/Tokyo", city: "Tokyo",
                       starts_at: 5.days.ago, ends_at: 2.days.ago)
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :success
  end

  test "switching the clock turns the Patterns etag over" do
    seed(days_back(14), flat(120))
    # The first visit of the day stamps `patterns_seen_at`, whose date is in
    # the key, so the etag to hold is the second one.
    get patterns_path

    get patterns_path
    etag = response.headers["ETag"]
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    patch profile_path, params: { user: { clock: "24h" } }
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :success
    assert_select ".part-tile__hours", text: "00:00 – 06:00"
  end

  test "the week has a bar per weekday and marks the ones with no data" do
    seed(days_back(3), flat(120))

    get patterns_path

    assert_select ".week__label", 7
    # A weekday with nothing in it shows no percentage at all, and its bar
    # keeps the empty tone.
    assert_select "svg.week__fill--none", minimum: 1
    assert_select ".week__day", 7 do |days|
      assert days.any? { |day| day.css(".week__pct").text.strip.empty? }
    end
    assert_select "svg.week__fill--target", minimum: 1
  end

  test "tags explain themselves against the days they do not mark" do
    seed(days_back(14), flat(120))
    sick_days = [ TODAY - 1, TODAY - 2 ]
    seed(sick_days, flat(260))
    sick_days.each { DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: it) }

    get patterns_path

    assert_select ".tag-row .tag-chip span", text: "Sick"
    assert_select ".tag-row__days", text: "2 days"
    assert_select ".tag-row__tir", text: /0%/
    assert_select ".tag-row__other", text: /100% on the other days/
    assert_select "a", text: "Hide these days"
  end

  test "with no tags at all the section invites you to add some" do
    seed(days_back(14), flat(120))

    get patterns_path

    assert_select ".meta", text: /Tag a few days in your diary/
  end

  test "hiding a tag's days changes every number except the tag comparison" do
    seed(days_back(14), flat(120))
    sick = [ TODAY - 1, TODAY - 2 ]
    seed(sick, flat(260))
    sick.each { DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: it) }

    get patterns_path
    with_sick = css_select(".rail-tile--tir .rail-tile__big b").first.text.strip

    get patterns_path(hide: [ "Sick" ])
    without = css_select(".rail-tile--tir .rail-tile__big b").first.text.strip

    assert_not_equal with_sick, without
    assert_equal "100", without
    # the comparison still knows what those days were like
    assert_select ".tag-row__tir", text: /0%/
    assert_select "a", text: "Show these days"
    assert_select ".chip--filter", text: /Sick days hidden/
  end

  test "hiding every day says so rather than showing zeros" do
    seed(days_back(14), flat(120))
    days_back(14).each { DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: it) }

    get patterns_path(hide: [ "Sick" ])

    assert_response :success
    assert_select ".meta", text: /Every day in this period is hidden/
  end

  test "an unknown tag name in the filter is ignored" do
    seed(days_back(14), flat(120))

    get patterns_path(hide: [ "Nonsense" ])

    assert_response :success
    assert_select ".chip--filter", 0
  end

  test "the hour by hour chart draws a slot per half hour with a median" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path

    assert_select ".hour-chart g[data-median]", 48
    assert_select ".hour-chart g[data-from='0'][data-to='30']"
    # The medians, and only those: the layers behind them are paler greens.
    assert_select ".hour-chart rect[fill='var(--green-500)']", 48
  end

  test "full range mode adds the outermost layer" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path
    usual = css_select(".hour-chart g rect").length

    get patterns_path(mode: "full")
    full = css_select(".hour-chart g rect").length

    assert_operator full, :>, usual
    assert_select ".chip[aria-pressed=true]", text: "Full range"
  end

  test "the weekday chips filter which days feed the slots" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path(dows: [ 0 ]) # Mondays only

    assert_response :success
    assert_select ".chip--day[aria-pressed=true]", 1
    # The chips are initials, with the day's name as their title.
    assert_select ".chip--day[aria-pressed=true][title=?]", "Mon", text: "M"
  end

  test "turning off the last weekday chip is refused" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path(dows: [])

    assert_select ".chip--day[aria-pressed=true]", 7
  end

  test "the rail carries delta chips against the period before" do
    seed(days_back(14), flat(120))                    # this fortnight: all in range
    seed((14...28).map { TODAY - it }, flat(260))      # the one before: all high

    get patterns_path

    assert_select ".rail-chip__pill--better", text: /\+\d+/
    assert_select ".rail-chip__tip", text: /against the period before/
    assert_select ".rail-chip__tip", text: /Aim for 70% or more/
  end

  test "the diary has no delta chips" do
    seed(days_back(28), flat(120))

    get diary_path

    assert_select ".rail-chip", 0
  end

  # The question now lives inside the open row, with the days it came from
  # (SPEC §8.4.2), so the flow starts by opening one.
  test "ask my clinic adds the question once" do
    shape = flat(120).merge((12 * 60...18 * 60).step(30).to_h { [ it, 260 ] })
    seed(days_back(14), shape)

    get patterns_path(open: "time_of_day_highs")
    ask = css_select(".pattern__action-form input[name='question[text]']").first
    assert ask.present?, "an open pattern with a question should offer to add it"

    assert_difference "Question.count", 1 do
      post questions_path, params: { question: { text: ask["value"] } }
    end

    get patterns_path(open: "time_of_day_highs")
    assert_select ".pattern__action--done", text: "On your appointment list"

    assert_no_difference "Question.count" do
      post questions_path, params: { question: { text: ask["value"] } }
    end
  end

  test "patterns reads the window's readings once" do
    seed(days_back(14), flat(120, every: 5))

    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] if payload[:name].to_s.exclude?("SCHEMA")
    end
    get patterns_path
    ActiveSupport::Notifications.unsubscribe(subscription)

    reading_queries = queries.grep(/FROM "glucose_readings"/).grep_v(HEADER_FRESHNESS_QUERIES)
    assert_operator reading_queries.length, :<=, 2,
                    "one pass for the rules, one for the slots — not one per section"
    reading_queries.each { assert_match(/"day" IN|"day" BETWEEN/, it) }
  end

  test "the window control works the same as on the diary" do
    seed(days_back(40), flat(120))

    get patterns_path(length: 30)

    assert_select ".period__label", text: "Last month"
    assert_select "a[rel=prev]"
  end

  test "an empty period says so" do
    get patterns_path

    assert_response :success
    assert_select ".meta", text: /No readings in this period yet/
  end
  # The palette: three greens, palest outward, over a warm outline.
  test "the hour-by-hour layers are three greens over a warm outline" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path(mode: "full")

    assert_select ".hour-chart rect[fill='var(--warm-200)'][opacity='0.55']", minimum: 1
    assert_select ".hour-chart rect[fill='var(--green-200)'][opacity='0.7']", 48
    assert_select ".hour-chart rect[fill='var(--green-400)'][opacity='0.55']", 48
    assert_select ".hour-chart rect[fill='var(--violet-300)']", 0
  end

  test "the hour chart carries a crosshair for the slot under the pointer" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path

    assert_select ".hour-chart line.chart-crosshair[hidden]", 1
  end
  # The filters update the section in place: a whole-page visit threw you back
  # to the top of a long page every time a weekday went off.
  test "the hour-by-hour section is its own frame" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path

    assert_select "turbo-frame#hour-by-hour .hour-chart"
    assert_select "turbo-frame#hour-by-hour .chip--day", 7
  end

  # And a tap on a chip is answered with that section alone. The whole page for
  # one chip ran twenty rules, the tag explanations and the experiments to
  # redraw a chart that costs 5 ms, and shipped 86 KB so the browser could keep
  # 35 (SPEC §8.4.6, §11.7).
  test "a frame request answers with the chart and nothing around it" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path(dows: [ 0 ]), headers: { "Turbo-Frame" => "hour-by-hour" }

    assert_response :success
    assert_select "turbo-frame#hour-by-hour .hour-chart"
    assert_select ".chip--day[aria-pressed=true]", 1
    assert_select ".part-tile", 0, "the day parts did not run"
    assert_select ".pattern", 0, "the rules did not run"
    assert_select ".rail", 0
    assert_select "body", 0, "no layout"
  end

  test "the frame draws the same chart the whole page would" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(260, every: 5))

    get patterns_path(dows: [ 0, 1, 2, 3 ])
    whole = css_select(".hour-chart g[data-median]").map { it["data-median"] }

    get patterns_path(dows: [ 0, 1, 2, 3 ]), headers: { "Turbo-Frame" => "hour-by-hour" }
    frame = css_select(".hour-chart g[data-median]").map { it["data-median"] }

    assert_equal whole, frame
    assert_predicate whole, :any?
  end

  test "the frame keeps the hidden tags out of the chart" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 2 ], flat(300, every: 5))
    DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: TODAY - 2)

    get patterns_path(hide: [ "Sick" ]), headers: { "Turbo-Frame" => "hour-by-hour" }

    assert_response :success
    assert_select ".hour-chart g[data-p100='300']", 0, "the sick day is out of the percentiles"
    assert_select ".hour-chart g[data-p100='120']", 48
  end

  test "the frame honours the mode pill" do
    seed(days_back(14), flat(120, every: 5))

    get patterns_path, headers: { "Turbo-Frame" => "hour-by-hour" }
    usual = css_select(".hour-chart g rect").length

    get patterns_path(mode: "full"), headers: { "Turbo-Frame" => "hour-by-hour" }

    assert_operator css_select(".hour-chart g rect").length, :>, usual
    assert_select ".chip[aria-pressed=true]", text: "Full range"
  end

  # The links inside the frame have to carry the rest of the view state, or a
  # second tap drops the window and the tags the first one was filtering.
  test "a chip inside the frame keeps the window and the hidden tags" do
    seed(days_back(30), flat(120, every: 5))

    get patterns_path(length: 30, hide: [ "Sick" ], dows: [ 0 ]),
        headers: { "Turbo-Frame" => "hour-by-hour" }

    assert_select ".chip--day[title='Tue']" do |links|
      href = links.first["href"]
      assert_includes href, "length=30"
      assert_includes href, "hide%5B%5D=Sick"
    end
  end
  # Each view rises in as you move between tabs; the diary is out
  # of it, because its cells rise one by one instead.
  test "a tab view rises in, and the diary does not" do
    seed(days_back(14), flat(120))

    get patterns_path
    assert_select ".card__body.view-rise"

    get appointment_desk_path
    assert_select ".card__body.view-rise"

    get reports_path
    assert_select ".card__body.view-rise"

    get diary_path
    assert_select ".card__body.view-rise", 0
  end

  # The bar keeps the same shape whatever the numbers are.
  test "the Time in range bar keeps a segment per bucket, empty or not" do
    # nothing below range at all, so two of the five buckets are zero
    seed(days_back(14), flat(120))

    get patterns_path

    assert_select ".rail-tile--tir .bar-svg rect", 5
    assert_select ".rail-tile--tir .bar-svg rect[width=?]", "0.0", minimum: 1
  end

  test "patterns revalidates to a 304 while nothing has changed" do
    seed(days_back(14), flat(120))

    # The first visit of the day writes `patterns_seen_at`, whose date is in
    # the key (§8.4.4) — so it is the *second* visit onwards that can 304, and
    # once a day is exactly as often as the default period can change.
    get patterns_path
    assert_response :success

    get patterns_path
    assert_response :success
    etag = response.headers["ETag"]
    assert etag.present?

    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    # New data breaks the match: the reader must never see a stale page.
    # (The clock moves first — frozen test time would give the rewritten
    # day_stat the same updated_at, which a real 12-hourly sync never does.)
    travel 1.hour
    seed([ TODAY ], flat(200))
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  test "adding a question breaks the patterns etag, so Ask links stay honest" do
    seed(days_back(14), flat(200))

    get patterns_path
    etag = response.headers["ETag"]

    Question.create!(text: "Why am I high in the afternoon?")

    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  # ---- the TLDR card (SPEC §8.4.1) -------------------------------------

  test "the card opens the tab, before the pattern list and with no header of its own" do
    seed(days_back(28), flat(120))

    get patterns_path

    assert_response :success
    # Inside the tab's frame, which is the first thing in the card's body.
    assert_select "turbo-frame#patterns > .tldr"
    assert_select ".tldr .tldr__pill", text: "Stable"
    assert_select ".tldr .tldr__headline"
    assert_select ".tldr .tldr__facts"
    assert_select ".tldr .tldr-part", 3
    assert_select ".tldr .tldr-part__label", text: "in range"
    assert_select ".tldr .tldr-part__label", text: "high"
    assert_select ".tldr .tldr-part__label", text: "low"
    assert_select ".section-rule span", text: "What's true right now"
  end

  test "the card leads with the lows when they rose, and the grey line says how much of the time they were" do
    # A fortnight that ran high with a low every night, after a fortnight in
    # range: time in range moved furthest for its own threshold, but more time
    # low is never to be hidden behind it, so the lows lead. Eight percent of
    # the time is twice the usual goal, which the grey line says in place of
    # when the lows were.
    seed(days_back(14), flat(200).merge((2 * 60...4 * 60).step(30).to_h { [ it, 60 ] }))
    seed((14...28).map { TODAY - it }, flat(120))

    get patterns_path

    assert_select ".tldr__pill", text: "Change"
    # The time is bound with no-break spaces in the page (`tldr_headline`), so
    # the spaces inside it are matched by anything.
    assert_select ".tldr__headline",
                  text: /\AMore time low than the 2 weeks before, about.two.hours a day more below range\.\z/
    assert_select ".tldr__facts > .s", 2
    assert_select ".tldr__facts", text: "8% of your time was low. The usual goal is under 4%."
  end

  test "the grey line says where the lows were, when they were under the usual goal" do
    # One low reading a night is 4% of the time: more than the fortnight
    # before, and not over the goal, so the card says when.
    seed(days_back(14), flat(120).merge({ 2 * 60 => 60, 2 * 60 + 30 => 60 }))
    seed((14...28).map { TODAY - it }, flat(120))

    get patterns_path

    assert_select ".tldr__facts > .s", 1
    assert_select ".tldr__facts", text: "All 14 low days were between 12 and 6 am."
  end

  def therapy_sheet = Therapy::Sheet.find_by(aid_app: "trio") || Therapy::Sheet.create!(aid_app: "trio", started_on: TODAY - 30)

  def write_change(day, name: "Basal rates")
    therapy_sheet.entries.create!(kind: "change", setting_key: "basal/rates", setting_name: name, changed_on: day)
  end

  test "the card names the trip and the Therapy change inside the period, under the headline" do
    seed(days_back(28), flat(120))
    ZonePeriod.create!(kind: "trip", zone: "Europe/London", city: "London",
                       starts_at: Time.utc(2026, 8, 10, 8), ends_at: Time.utc(2026, 8, 14, 20))
    write_change(TODAY - 3)

    get patterns_path

    # In full the two are 88 characters, too many for two lines of the
    # narrowest card, so the line says the dates alone.
    assert_select ".tldr__notes",
                  text: "This period includes a trip (10–14 Aug) and a Therapy change (18 Aug)."
    assert_select ".tldr__headline + .tldr__notes + .tldr__facts"
  end

  test "a period with no trip and no change draws no notes line" do
    seed(days_back(28), flat(120))
    write_change(TODAY - 20)

    get patterns_path

    assert_select ".tldr__notes", count: 0
  end

  test "writing a Therapy change turns the Patterns etag over, and so does deleting an older one" do
    seed(days_back(28), flat(120))
    older = write_change(TODAY - 5)
    get patterns_path

    get patterns_path
    etag = response.headers["ETag"]
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    travel 1.hour
    write_change(TODAY - 2, name: "Insulin sensitivity")
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
    assert_select ".tldr__notes", text: "This period includes two Therapy changes (16–19 Aug)."

    # The newest change is still the newest, so only the count tells this one.
    etag = response.headers["ETag"]
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified
    older.destroy!
    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
    assert_select ".tldr__notes", text: "This period includes a change to Insulin sensitivity on 19 Aug."
  end

  test "a number that moved wears a drawn arrow, a size and a name a screen can read" do
    seed(days_back(14), flat(200).merge((2 * 60...4 * 60).step(30).to_h { [ it, 60 ] }))
    seed((14...28).map { TODAY - it }, flat(120))

    get patterns_path

    # In range fell, high rose and so did low: all three the other way, so all
    # three orange, and the arrow is an SVG of the app's own rather than a typed
    # character.
    assert_select ".tldr-part:nth-child(1) .tldr-change--warn[role=img][aria-label=?]",
                  "down 100, not as good as before" do
      assert_select "svg.tldr-change__arrow path", 2
    end
    assert_select ".tldr-part:nth-child(2) .tldr-change--warn[role=img][aria-label=?]",
                  "up 92, not as good as before"
    assert_select ".tldr-part:nth-child(3) .tldr-change--warn[aria-label=?]",
                  "up 8, not as good as before"
    assert_select ".tldr-change--warn", 3
    assert_select ".tldr-change", text: /\A\s*92\s*\z/
    assert_no_match(/[↑↓]/, css_select(".tldr").to_s, "no typed arrows")
  end

  test "the day is in the markup as one bar, for the widths where the rail is not beside it" do
    seed(days_back(28), flat(120))

    get patterns_path

    # Whether it shows is CSS (the `.layout` query); that it is there is not.
    assert_select ".tldr .tldr__day .bar--10 svg[role=img][aria-label=?]",
                  "An average day: 100% in range, 0% high, 0% low"
    assert_select ".tldr .tldr__day rect", 3
  end

  test "with the sensor mostly off the card says there is not enough to compare, and why" do
    # Four readings a day: the interval detector still says five minutes, so
    # sensor wear is about one percent.
    seed(days_back(14), { 0 => 120, 300 => 120, 700 => 120, 1100 => 120 })

    get patterns_path

    assert_select ".tldr"
    assert_select ".tldr__pill", false, "there is no word to say over data we did not see"
    assert_select ".tldr__headline", text: "Not enough to compare with the 2 weeks before."
    assert_select ".tldr__facts", text: /Your sensor was off \d+% of the last 2 weeks\./
    assert_select ".tldr .tldr-part", 3
    assert_select ".tldr .tldr-change", false, "and no number claims to have moved"
  end

  test "a first period has nothing before it and says so" do
    seed(days_back(14), flat(120))

    get patterns_path

    assert_select ".tldr__pill", false
    assert_select ".tldr__headline", text: "Not enough to compare with the 2 weeks before."
    assert_select ".tldr__facts", text: "There's nothing from the 2 weeks before to compare with."
    assert_select ".tldr .tldr-change", false
  end

  test "with a few days of readings the card says how few, not that the sensor was off" do
    seed(days_back(5), flat(120))

    get patterns_path

    assert_select ".tldr__facts", text: "Diaberry has only five days of readings in this period."
  end

  test "the seal is one accessible image, tinted by state" do
    # In range 58% of every day, the same each day: steady, but not at goal.
    seed(days_back(28), flat(120).merge((14 * 60...1440).step(30).to_h { [ it, 250 ] }))

    get patterns_path

    assert_select ".tldr:not(.tldr--goal)"
    assert_select ".tldr__seal-svg[role=img][aria-label=Stable]"
    assert_select ".tldr__seal-svg circle[fill=?]", "var(--ink-400)"
  end

  test "a steady period at goal has a green seal, and a screen reader is told why" do
    seed(days_back(28), flat(120))

    get patterns_path

    assert_select ".tldr.tldr--stable.tldr--goal"
    assert_select ".tldr__pill", text: "Stable"
    assert_select ".tldr__seal-svg[role=img][aria-label=?]", "Stable, and at the usual goals"
    assert_select ".tldr__seal-svg circle[fill=?]", "var(--green-500)"
  end

  test "a day that moved in the period before breaks the etag, so the card cannot go stale" do
    seed(days_back(28), flat(120))

    get patterns_path
    etag = response.headers["ETag"]
    assert_response :success

    travel 1.hour
    seed([ TODAY - 20 ], flat(60))   # a day in the previous fortnight, not this one

    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  # ---- what's true right now (SPEC §8.4.2) -----------------------------

  test "a pattern row is closed until asked, and then exactly one is open" do
    seed(days_back(14), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55, 12 * 60 => 260, 13 * 60 => 260 }))

    get patterns_path
    assert_select ".pattern", minimum: 2
    assert_select ".pattern__sources", false, "nothing is open until something is asked"
    assert_select ".pattern.is-open", false

    get patterns_path(open: "low_days")
    assert_select ".pattern.is-open", 1
    assert_select "#pattern-low_days.is-open", 1
    assert_select ".pattern__sources", 1
    assert_select ".pattern__lead", text: "Lows of 15 minutes or more, or under 3.0 mmol/L"
  end

  test "an unknown or muted rule name in the URL opens nothing rather than erroring" do
    seed(days_back(14), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "no_such_rule")

    assert_response :success
    assert_select ".pattern__sources", false
  end

  test "an open row shows three days, the rest behind one line, and all of them on request" do
    seed(days_back(14), flat(120))
    seed(days_back(9), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")
    assert_select ".source-row", 3
    assert_select ".source-more__count", text: "6 more days like this."
    assert_select ".source-more__link", text: "See those too"

    get patterns_path(open: "low_days", all: 1)
    assert_select ".source-row", 9
    assert_select ".source-more", false, "there is nothing left behind the line"
  end

  test "one day behind the line reads in the singular" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")

    assert_select ".source-more__count", text: "1 more day like this."
    assert_select ".source-more__link", text: "See this too"
  end

  test "a source row is a link to that day, and draws that day's trace" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(120, every: 5).merge({ 150 => 55, 155 => 55, 160 => 55 }))
    seed([ TODAY - 2 ], flat(120, every: 5).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")

    assert_select "a.source-row[href=?]", day_path(TODAY - 1)
    assert_select ".source-row__label", text: (TODAY - 1).strftime("%a %-d %b")
    assert_select ".source-row .spark rect[fill=?]", "var(--green-200)"
    assert_select ".source-row .spark path[d^=?]", "M"
    assert_select ".source-row .spark circle[fill=?]", "var(--coral-500)"
  end

  test "the counterweight is under the rows, and says what the claim leaves out" do
    seed(days_back(14), flat(120, every: 5))
    # A lever that fires, so the body is not already the counterweight — the
    # grey line is suppressed when it would repeat the body (SPEC §8.4.2).
    lows = [ TODAY - 1, TODAY - 3, TODAY - 5 ]
    seed(lows, flat(120, every: 5).merge({ 90 => 55, 95 => 55, 100 => 55 }))
    doses = lows.to_h { [ it - 1, [ { minute: 1410, units: 1.2 } ] ] }
    seed(doses.keys, flat(120, every: 5), treatments: doses)

    get patterns_path(open: "low_days")

    assert_select ".pattern__body", text: /followed a bolus after 11 pm/
    assert_select ".pattern__counter", text: "Eleven nights had nothing under 3.9 mmol/L."
  end

  test "the grey line is not the body said twice" do
    seed(days_back(14), flat(120, every: 5))
    seed(days_back(3), flat(120, every: 5).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")

    # Nothing led to these lows, so the body already carries the denominator.
    assert_select ".pattern__body", text: /had nothing under 3.9 mmol\/L\./
    assert_select ".pattern__counter", false
  end

  test "a claim with no days to show has no chevron and does not open" do
    seed(days_back(14), flat(120))

    get patterns_path(open: "no_lows")

    assert_select "#pattern-no_lows .pattern__title", text: "No lows in this period."
    assert_select "#pattern-no_lows a.pattern__row", false, "nothing to open, so nothing to press"
    assert_select "#pattern-no_lows .pattern__caret", false
    assert_select "#pattern-no_lows .pattern__sources", false
  end

  test "opening a row breaks the etag, so the URL and the page cannot disagree" do
    seed(days_back(14), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path
    etag = response.headers["ETag"]

    get patterns_path(open: "low_days"), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success

    open_etag = response.headers["ETag"]
    get patterns_path(open: "low_days", all: 1), headers: { "HTTP_IF_NONE_MATCH" => open_etag }
    assert_response :success
  end

  test "an open row still reads the window's readings once" do
    seed(days_back(14), flat(120, every: 5).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] if payload[:name].to_s.exclude?("SCHEMA")
    end
    get patterns_path(open: "low_days", all: 1)
    ActiveSupport::Notifications.unsubscribe(subscription)

    reading_queries = queries.grep(/FROM "glucose_readings"/).grep_v(HEADER_FRESHNESS_QUERIES)
    assert_operator reading_queries.length, :<=, 2,
                    "the sparklines slice the readings already loaded"
    # One load for the period, every kind — plus the day before the first, for
    # the temp basal that was already running at midnight when the overnight
    # rules ask what the loop gave. Both are memoised: this is two
    # whatever the period holds, not one a day.
    assert_operator queries.grep(/FROM "treatments"/).length, :<=, 2,
                    "one treatments load for the period, and one for the night before it"
    assert_operator queries.grep(/FROM "basal_profiles"/).length, :<=, 1,
                    "the profiles load once for the period, not once a day"
  end

  # ---- door one: try an experiment from a pattern (SPEC §8.4.2) --------

  test "try an experiment opens the form with that pattern's own part of the day" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")
    link = css_select(".pattern__actions a.experiment__action--go").first

    assert_equal "Try an experiment", link.text
    assert_match(/experiment=new/, link["href"])
    assert_match(/window=nights/, link["href"])
    assert_match(/rule=low_days/, link["href"])
    # No anchor: a fragment is never sent to the server and fetch strips it from
    # the response, so a frame never learns there was one (§8.5). The card
    # brings itself into view instead.
    assert_no_match(/#/, link["href"])

    get patterns_path(experiment: "new", rule: "low_days", window: "nights")
    assert_select ".exp-form__slot[data-controller=?]", "into-view"
  end

  test "each rule pre-selects the window it is about" do
    seed(days_back(14), flat(120))

    { "low_days" => "nights",
      "time_of_day_highs" => "afternoons",
      "dawn_climb" => "mornings" }.each do |rule, window|
      get patterns_path(experiment: "new", window: window, rule: rule)

      assert_select ".exp-chip.is-on span", text: Experiment::WINDOWS.fetch(window)[:chip]
      assert_select "input[name=?][value=?]", "experiment[pattern_rule]", rule
      assert_select "input[name=?][value=?]", "experiment[source]", "pattern"
    end
  end

  test "a run started from a pattern remembers which one" do
    seed(days_back(14), flat(120))

    post experiments_path, params: { experiment: { text: "lowering my overnight basal",
                                                   window: "nights", days: 14,
                                                   source: "pattern",
                                                   pattern_rule: "low_days" }, length: 14 }

    run = Experiment.sole
    assert_equal "pattern", run.source
    assert_equal "low_days", run.pattern_rule
    assert_equal "nights", run.window
  end

  test "the form opened by itself is a plain one" do
    seed(days_back(14), flat(120))

    get patterns_path(experiment: "new")

    assert_select "input[name=?][value=?]", "experiment[source]", "manual"
    rule_field = css_select("input[name='experiment[pattern_rule]']").sole
    assert rule_field["value"].blank?, "no pattern behind it"
  end

  test "an edit carries no door: a run cannot change where it came from" do
    seed(days_back(14), flat(120))
    run = Experiment.create!(text: "x", window: "all", days: 14, started_on: TODAY,
                             source: "pattern", pattern_rule: "low_days")

    get patterns_path(experiment: run.id, edit: run.id)

    assert_select ".experiment input[name=?]", "experiment[source]", false
    assert_select ".experiment input[name=?]", "experiment[pattern_rule]", false
  end

  # ---- Ignore (SPEC §8.4.2) --------------------------------------------

  test "ignore takes the row away, and it stays away on reload" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")
    assert_select ".pattern__title", text: /you went under 3\.9/

    assert_difference "PatternMute.count", 1 do
      post pattern_mutes_path, params: { rule: "low_days", length: 14 }
    end
    assert_redirected_to patterns_path(length: 14)

    get patterns_path
    assert_select ".pattern__title", { text: /you went under 3\.9/, count: 0 },
                  "an ignored pattern does not come back on the next visit"
  end

  test "ignore keeps the period and the hidden tags it was pressed under" do
    seed(days_back(30), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))
    DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: TODAY - 20)

    post pattern_mutes_path, params: { rule: "low_days", length: 30, hide: [ "Sick" ] }

    assert_redirected_to patterns_path(length: 30, hide: [ "Sick" ])
  end

  # Mornings and afternoons both above range, so the rule can be about either.
  # Still in range at six, or the climb would go ahead of the mornings, and back
  # in range at noon, or it would be one long high and that row would go first.
  def seed_two_high_parts
    seed(days_back(14), flat(120).merge((6 * 60 + 30...17 * 60).step(30).to_h { [ it, 260 ] })
                                 .merge((7 * 60...8 * 60).step(30).to_h { [ it, 120 ] }).merge(12 * 60 => 120))
  end

  test "ignore is about one part of the day, and the next gets its turn tomorrow, not now" do
    seed_two_high_parts
    get patterns_path(open: "time_of_day_highs")
    ignored = css_select("#pattern-time_of_day_highs .pattern__title").text
    assert_match(/afternoons ran above range/, ignored)
    before = css_select(".pattern").map { it["id"] }

    post pattern_mutes_path, params: { rule: "time_of_day_highs", subject: "afternoon", length: 14 }

    get patterns_path
    assert_equal before - [ "pattern-time_of_day_highs" ], css_select(".pattern").map { it["id"] },
                 "the spot is empty and the others did not move"

    travel 1.day
    get patterns_path(length: 14)
    assert_select "#pattern-time_of_day_highs .pattern__title", text: /mornings ran above range/
  end

  test "an ignore with no subject, from before low days had one, still covers them" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))
    PatternMute.create!(rule: "low_days", subject: "", muted_until: TODAY + 30,
                        created_at: 60.days.ago, updated_at: 60.days.ago)

    get patterns_path(more: 1)
    assert_select "#pattern-low_days", false
  end

  test "the page is fresh when the day turns, so an empty spot fills" do
    seed_two_high_parts
    PatternMute.ignore!("time_of_day_highs", "afternoon")
    fixed = { length: 14, start: (TODAY - 13).iso8601 }
    2.times { get patterns_path(fixed) } # the first one stamps the visit
    etag = response.headers["ETag"]

    get patterns_path(fixed), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    travel 1.day
    get patterns_path(fixed), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  # ---- See more (SPEC §8.4.2) ------------------------------------------

  # Lows, big boluses, highs, a climb and four good days: more than three
  # things to say.
  def seed_plenty
    seed(days_back(14), flat(120).merge((6 * 60...17 * 60).step(30).to_h { [ it, 300 ] }))
    seed(days_back(14).last(4), flat(120))
    lows = days_back(6)
    seed(lows, flat(120).merge((6 * 60...17 * 60).step(30).to_h { [ it, 300 ] }).merge({ 150 => 50 }),
         treatments: lows.to_h { [ it, [ { minute: 60, units: 9.0 } ] ] })
  end

  test "three show, the rest are one line, and the line opens and shuts" do
    seed_plenty
    get patterns_path
    assert_select ".pattern", 3
    link = css_select(".patterns-more a").sole
    assert_equal "See more", link.text
    shown = css_select(".pattern").map { it["id"] }

    get link["href"]
    assert_operator css_select(".pattern").length, :>, 3
    assert_equal shown, css_select(".pattern").first(3).map { it["id"] }
    assert_select "[data-accordion-key=patterns-more] .pattern", minimum: 1
    close = css_select(".patterns-more a").sole
    assert_equal "See less", close.text
    assert_equal "patterns-more", close["data-accordion-closes"]
    assert_no_match(/more=/, close["href"])
  end

  test "three patterns and nothing behind them have no see more" do
    engine = Insights::Engine.allocate
    rows = %w[a b c].map { Insights::Candidate.new(rule: it, tone: :note, title: it, body_source: "") }
    engine.define_singleton_method(:shown) { rows }
    engine.define_singleton_method(:rest) { [] }
    seed_plenty

    original = Insights::Engine.method(:new)
    Insights::Engine.define_singleton_method(:new) { |*, **| engine }
    get patterns_path

    assert_select ".pattern", 3
    assert_select ".patterns-more", false
  ensure
    Insights::Engine.define_singleton_method(:new, original) if original
  end

  test "a row in the rest opens, keeps the list open, and is found by its name in the URL" do
    seed_plenty
    get patterns_path(more: 1)
    row = css_select("[data-accordion-key=patterns-more] a.pattern__row").first
    assert_match(/more=1/, row["href"])
    rule = row.parent["id"].delete_prefix("pattern-")

    get patterns_path(open: rule)
    assert_select "#pattern-#{rule}.is-open", 1
    assert_select ".patterns-more a", text: "See less"
    assert_no_match(/open=/, css_select(".patterns-more a").sole["href"], "shutting the list shuts the row in it")
  end

  test "ignoring with the list open keeps it open" do
    seed_plenty
    post pattern_mutes_path, params: { rule: "low_days", subject: "night", length: 14, more: "1" }

    assert_redirected_to patterns_path(length: 14, more: 1)
  end

  test "with every spot ignored today the line is all that is left" do
    seed_plenty
    get patterns_path
    css_select(".pattern").each { PatternMute.ignore!(it["id"].delete_prefix("pattern-")) }

    get patterns_path
    assert_select ".pattern", false
    assert_select ".patterns-more a", text: "See more"
  end

  test "opening the list breaks the etag" do
    seed_plenty
    2.times { get patterns_path } # the first one stamps the visit
    get patterns_path(more: 1), headers: { "HTTP_IF_NONE_MATCH" => response.headers["ETag"] }

    assert_response :success
  end

  test "an ignored pattern returns when its season is up" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))
    post pattern_mutes_path, params: { rule: "low_days", length: 14 }

    get patterns_path
    assert_select ".pattern__title", { text: /you went under 3\.9/, count: 0 }

    PatternMute.find_by(rule: "low_days").update!(muted_until: TODAY - 1)

    get patterns_path
    assert_select ".pattern__title", text: /you went under 3\.9/
  end

  test "ignoring breaks the etag, so the row cannot come back from a cache" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path
    etag = response.headers["ETag"]

    travel 1.second
    PatternMute.ignore!("low_days")

    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  # ---- Ask my clinic, and the flash on the desk (SPEC §8.5) ------------

  test "ask my clinic files the question and lands on the desk with it flashing" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")
    ask = css_select(".pattern__action-form input[name='question[text]']").first["value"]

    assert_difference "Question.count", 1 do
      post questions_path, params: { question: { text: ask }, after: "appointments" }
    end

    question = Question.sole
    assert_redirected_to appointment_desk_path(asked: question.id)

    follow_redirect!
    assert_select ".ask-row--flash", 1
    assert_select ".ask-row--flash .ask-row__text span", text: ask
  end

  test "only the question that just arrived flashes" do
    Question.create!(text: "An older question")
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    post questions_path, params: { question: { text: "A new one" }, after: "appointments" }
    follow_redirect!

    assert_select ".ask-row", 2
    assert_select ".ask-row--flash", 1
    assert_select ".ask-row--flash .ask-row__text span", text: "A new one"
  end

  test "without the after param the desk is not where you end up" do
    post questions_path, params: { question: { text: "Asked from the desk itself" } }

    assert_response :redirect
    assert_not_equal appointment_desk_path(asked: Question.sole.id), response.location
  end

  test "a question already on the list is a link to the desk rather than a second copy" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")
    ask = css_select(".pattern__action-form input[name='question[text]']").first["value"]
    post questions_path, params: { question: { text: ask }, after: "appointments" }

    get patterns_path(open: "low_days")

    # The window travels with it: `default_url_options` carries the period
    # across the app, so the desk opens on the same fortnight.
    assert_select "a.pattern__action--done[href=?]", appointment_desk_path(length: 14),
                  text: "On your appointment list"
    assert_select ".pattern__action--ask", false
  end

  test "the three actions sit under the sources, in a fixed order" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    get patterns_path(open: "low_days")

    assert_select ".pattern__actions .pattern__action", 2
    assert_select ".pattern__actions .pattern__action--ask", text: "Ask my clinic"
    assert_select ".pattern__actions .pattern__action--ignore", text: "Ignore"
  end

  # ---- what I'm trying (SPEC §8.4.3) -----------------------------------

  test "with nothing running the section invites you to try something" do
    seed(days_back(14), flat(120))

    get patterns_path

    assert_select ".section-rule span", text: "What I'm trying"
    assert_select ".exp-pitch__title", text: "Test a change, get an answer"
    assert_select ".exp-pitch__body",
                  text: "See whether a change actually improves your time in range, instead of guessing."
    assert_select ".exp-pitch a", text: "Try an experiment"
    assert_select ".exp-slim", false
  end

  test "the form opens on the URL, with the whole day and a fortnight selected" do
    seed(days_back(14), flat(120))

    get patterns_path(experiment: "new")

    assert_select ".exp-form"
    assert_select ".exp-form__label", text: "What do you want to test?"
    assert_select ".exp-chip.is-on span", text: "the whole day"
    assert_select ".exp-chip.is-on span", text: "2 weeks"
    assert_select ".exp-chip", 9, "five windows and four lengths"
    assert_select "input[type=submit][value=?]", "Start experiment"
    assert_select ".exp-form__promise", text: /We will leave it alone until .+, then tell you what it did\./
  end

  test "a door can pre-select the window and the length" do
    seed(days_back(14), flat(120))

    get patterns_path(experiment: "new", window: "nights", days: 30)

    assert_select ".exp-chip.is-on span", text: "nights"
    assert_select ".exp-chip.is-on span", text: "1 month"
  end

  test "a window or a length the form does not offer falls back rather than erroring" do
    seed(days_back(14), flat(120))

    get patterns_path(experiment: "new", window: "teatime", days: 21)

    assert_response :success
    assert_select ".exp-chip.is-on span", text: "the whole day"
    assert_select ".exp-chip.is-on span", text: "2 weeks"
  end

  test "the seventeen ideas travel to the field in their fixed order" do
    seed(days_back(14), flat(120))

    get patterns_path(experiment: "new")
    ideas = JSON.parse(css_select("[data-cycle-placeholder-ideas-value]").first["data-cycle-placeholder-ideas-value"])

    assert_equal 17, ideas.length
    assert_equal "pre-bolusing 20 minutes at breakfast", ideas.first
    assert_equal "rotating injection sites weekly", ideas.last
  end

  test "starting one records today, the source and the flash" do
    seed(days_back(14), flat(120))

    assert_difference "Experiment.count", 1 do
      post experiments_path, params: { experiment: { text: "a walk after dinner",
                                                     window: "evenings", days: 30 }, length: 14 }
    end

    run = Experiment.sole
    assert_equal "a walk after dinner", run.text
    assert_equal "evenings", run.window
    assert_equal 30, run.days
    assert_equal TODAY, run.started_on
    assert_equal "manual", run.source
    assert_equal "running", run.state

    assert_match(/Experiment started\./, flash[:experiment_started]["text"])
    assert_not flash[:experiment_started]["see_it"], "we are already in Patterns"
    assert_redirected_to patterns_path(length: 14, anchor: "experiments")
  end

  test "a source the app does not have a door for is not taken from the form" do
    post experiments_path, params: { experiment: { text: "x", window: "all", days: 14,
                                                   source: "smuggled" } }

    assert_equal "manual", Experiment.sole.source
  end

  test "an empty field saves nothing and reopens the form" do
    seed(days_back(14), flat(120))

    assert_no_difference "Experiment.count" do
      post experiments_path, params: { experiment: { text: "  ", window: "all", days: 14 } }
    end

    assert_redirected_to patterns_path(experiment: "new")
  end

  test "a running row says which day of how many, and until when" do
    seed(days_back(14), flat(120))
    run = Experiment.create!(text: "lowering my overnight basal", window: "nights", days: 14,
                             started_on: TODAY - 5, source: "manual")

    get patterns_path

    assert_select "#experiment-#{run.id} .experiment__badge", text: "Experiment running"
    assert_select "#experiment-#{run.id} .experiment__text", text: "lowering my overnight basal"
    assert_select "#experiment-#{run.id} .experiment__meta",
                  text: "Day 6 of 14 · watching your nights until #{I18n.l(run.end_on, format: '%-d %B')}."
    assert_select ".exp-slim a", text: "Try an experiment", count: 1
    assert_select ".exp-pitch", false, "the invitation goes once it has been accepted"
  end

  test "the ring empties as the run fills" do
    run = Experiment.create!(text: "x", window: "all", days: 14, started_on: TODAY,
                             source: "manual")
    seed(days_back(14), flat(120))

    get patterns_path
    assert_select ".experiment__ring circle[stroke-dashoffset=?]", "128.3"

    run.update!(started_on: TODAY - 13)
    get patterns_path
    assert_select ".experiment__ring circle[stroke-dashoffset=?]", "0.0"
  end

  test "a row opens on the URL and offers what you can do about it" do
    seed(days_back(14), flat(120))
    run = Experiment.create!(text: "a walk after dinner", note: "my nurse suggested it",
                             window: "evenings", days: 14, started_on: TODAY, source: "manual")

    get patterns_path
    assert_select "#experiment-#{run.id}:not(.is-open)"
    assert_select ".experiment__open[hidden] .experiment__actions", 1,
                  "shut, the panel is in the page so a press can unfold it at once"
    assert_select "a.experiment__row[data-accordion-opens=?]", "experiment-#{run.id}"

    get patterns_path(experiment: run.id)
    assert_select "#experiment-#{run.id}.is-open"
    assert_select ".experiment__open[hidden]", false
    assert_select ".experiment__note", text: "Why: my nurse suggested it"
    assert_select ".experiment__action", text: "Edit it"
    assert_select ".experiment__action", text: "Stop watching"
  end

  test "editing opens the same card, and saving keeps the row open" do
    seed(days_back(14), flat(120))
    run = Experiment.create!(text: "a walk after dinner", window: "evenings", days: 14,
                             started_on: TODAY, source: "manual")

    get patterns_path(experiment: run.id, edit: run.id)
    assert_select ".experiment .exp-form__label", text: "What are you testing?"
    assert_select ".experiment input[type=submit][value=?]", "Save the change"
    assert_select ".experiment__actions", false, "the card replaces them while it is open"

    patch experiment_path(run), params: { experiment: { text: "two walks after dinner",
                                                        window: "nights", days: 30 }, length: 14 }

    assert_equal "two walks after dinner", run.reload.text
    assert_equal "nights", run.window
    assert_equal 30, run.days
    assert_redirected_to patterns_path(length: 14, experiment: run.id)

    follow_redirect!
    assert_select "#experiment-#{run.id}.is-open"
    assert_select ".experiment__text", text: "two walks after dinner"
  end

  test "a row that was open before an edit is re-rendered, not answered from a cache" do
    seed(days_back(14), flat(120))
    run = Experiment.create!(text: "a walk after dinner", window: "evenings", days: 14,
                             started_on: TODAY, source: "manual")

    get patterns_path(experiment: run.id)
    etag = response.headers["ETag"]
    assert_response :success

    # The clock moves first: frozen test time would stamp the edit with the
    # same `updated_at` the render already carried, which no real edit does.
    travel 1.second
    patch experiment_path(run), params: { experiment: { text: "two walks after dinner",
                                                        window: "evenings", days: 14 } }

    get patterns_path(experiment: run.id), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success, "the same URL, a changed row: it cannot come back as a 304"
    assert_select ".experiment__text", text: "two walks after dinner"
  end

  test "an edit cannot move a run to a different door" do
    run = Experiment.create!(text: "x", window: "all", days: 14, started_on: TODAY,
                             source: "therapy", pattern_rule: nil)

    patch experiment_path(run), params: { experiment: { text: "x", window: "all", days: 14,
                                                        source: "manual" } }

    assert_equal "therapy", run.reload.source
  end

  test "stopping closes it and takes the row away" do
    seed(days_back(14), flat(120))
    run = Experiment.create!(text: "a walk after dinner", window: "evenings", days: 14,
                             started_on: TODAY, source: "manual")

    post stop_experiment_path(run), params: { length: 14 }

    assert_equal "closed", run.reload.state
    assert_equal "stopped", run.outcome
    assert_redirected_to patterns_path(length: 14)

    get patterns_path
    assert_select "#experiment-#{run.id}", false
    assert_select ".exp-pitch__title", text: "Test a change, get an answer"
  end

  test "the warning shows at three running, and saving still works" do
    seed(days_back(14), flat(120))
    2.times { |i| Experiment.create!(text: "run #{i}", window: "all", days: 14,
                                     started_on: TODAY, source: "manual") }

    get patterns_path(experiment: "new")
    assert_select ".exp-form__warning", false

    Experiment.create!(text: "third", window: "all", days: 14, started_on: TODAY, source: "manual")

    get patterns_path(experiment: "new")
    assert_select ".exp-form__warning",
                  text: "Three experiments are already running. Overlapping changes make every verdict harder to trust."

    assert_difference "Experiment.count", 1 do
      post experiments_path, params: { experiment: { text: "a fourth", window: "all", days: 14 } }
    end
  end

  test "an edit is never over the limit: it is not a fourth thing" do
    seed(days_back(14), flat(120))
    runs = 3.times.map { |i| Experiment.create!(text: "run #{i}", window: "all", days: 14,
                                                started_on: TODAY, source: "manual") }

    get patterns_path(experiment: runs.first.id, edit: runs.first.id)

    assert_select ".exp-form__warning", false
  end

  test "the status line renders where it was pressed, and only once" do
    seed(days_back(14), flat(120))
    post experiments_path, params: { experiment: { text: "a walk", window: "all", days: 14 } }
    follow_redirect!

    assert_select ".experiment-line", 1
    assert_select ".experiment-line__text", text: /Experiment started\./
    assert_select ".experiment-line__link", false, "already in Patterns"

    get patterns_path
    assert_select ".experiment-line", false, "a flash is read once"
  end

  test "a door off Patterns gets the link back to it" do
    Therapy::Sheet.create!(aid_app: "trio") if defined?(Therapy::Sheet) && Therapy::Sheet.count.zero?
    post experiments_path, params: { experiment: { text: "a walk", window: "all", days: 14 },
                                     back: "therapy" }

    assert flash[:experiment_started]["see_it"]
  end

  test "starting one breaks the etag" do
    seed(days_back(14), flat(120))

    get patterns_path
    etag = response.headers["ETag"]

    travel 1.second
    Experiment.create!(text: "x", window: "all", days: 14, started_on: TODAY, source: "manual")

    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  # ---- verdicts, actions and the history (SPEC §8.4.3) -----------------

  def decided(verdict, before: 71.0, since: 84.0, ahead: 99, settles: nil, reason: nil,
              **overrides)
    delta = since && before ? since - before : nil
    half = settles ? 12.0 : 2.0
    Experiment.create!({ text: "a walk after dinner", window: "evenings", days: 14,
                         started_on: TODAY - 20, source: "manual",
                         verdict: verdict, decided_on: TODAY - 6,
                         verdict_data: { "verdict" => verdict, "reason" => reason,
                                         "before_pct" => before, "since_pct" => since,
                                         "delta" => delta,
                                         "ci_low" => delta && delta - half,
                                         "ci_high" => delta && delta + half,
                                         "ahead_pct" => ahead, "settles_days" => settles,
                                         "before_days" => 14, "since_days" => 14,
                                         "coverage_before" => reason ? 41 : 100,
                                         "coverage_since" => reason ? 57 : 100 } }.merge(overrides))
  end

  test "a decided row wears its verdict, its line and its two bars" do
    seed(days_back(14), flat(120))
    run = decided("working")

    get patterns_path

    assert_select "#experiment-#{run.id} .experiment__badge", text: "Experiment running", count: 0
    assert_select "#experiment-#{run.id} .experiment__badge", text: "It worked"
    assert_select "#experiment-#{run.id} .experiment__mark--working"
    assert_select "#experiment-#{run.id} .experiment__meta",
                  text: "Time in range in your evenings went from 71% to 84% over two weeks."
    assert_select "#experiment-#{run.id} .experiment__bar", 2
    assert_select "#experiment-#{run.id} .experiment__bar-fill[fill=?]", "var(--green-500)", false
    assert_select "#experiment-#{run.id} .experiment__bar-fill rect[fill=?]", "var(--green-500)"
    assert_select "#experiment-#{run.id} .experiment__bar-label--good", text: /84%/
  end

  test "each verdict draws its own mark" do
    seed(days_back(14), flat(120))
    %w[working flat other coin_toss unclear].each do |verdict|
      Experiment.delete_all
      run = decided(verdict, settles: verdict == "coin_toss" ? 30 : nil,
                             reason: verdict == "unclear" ? "sensor" : nil)

      get patterns_path

      assert_select "#experiment-#{run.id} .experiment__mark--#{verdict}", 1, verdict
    end
  end

  test "a decided row offers archiving, and asking where it is worth something" do
    seed(days_back(14), flat(120))
    worked = decided("working")

    get patterns_path(experiment: worked.id)
    assert_select ".experiment__action", text: "Archive it"
    assert_select ".experiment__action", text: "Test for longer"
    assert_select ".experiment__action", { text: "Ask my clinic", count: 0 },
                  "nothing to ask about a change that worked"

    Experiment.delete_all
    went_other_way = decided("other", before: 78.0, since: 67.0)

    get patterns_path(experiment: went_other_way.id)
    assert_select ".experiment__action", text: "Ask my clinic"
  end

  test "asking about a verdict files the question and lands on the desk" do
    seed(days_back(14), flat(120))
    run = decided("other", before: 78.0, since: 67.0)

    get patterns_path(experiment: run.id)
    ask = css_select(".experiment__action-form input[name='question[text]']").first["value"]

    assert_equal "I tried a walk after dinner for two weeks and my evenings went from 78% to " \
                 "67% in range. What do you make of that?", ask

    assert_difference "Question.count", 1 do
      post questions_path, params: { question: { text: ask }, after: "appointments" }
    end
    assert_redirected_to appointment_desk_path(asked: Question.sole.id)
  end

  test "archiving closes it and moves it out of the section" do
    seed(days_back(14), flat(120))
    run = decided("working")

    post archive_experiment_path(run), params: { length: 14 }

    assert_equal "closed", run.reload.state
    assert_equal "archived", run.outcome
    assert_equal "working", run.verdict, "the answer is what was archived"

    get patterns_path
    assert_select "#experiment-#{run.id}", false
  end

  test "testing for longer steps up a length and clears the answer" do
    seed(days_back(14), flat(120))
    run = decided("coin_toss", ahead: 82, settles: 30)

    post extend_run_experiment_path(run), params: { length: 14 }

    run.reload
    assert_equal 30, run.days
    assert_equal "running", run.state
    assert_nil run.verdict
    assert_nil run.verdict_data
    assert_nil run.decided_on
    assert_equal TODAY - 20, run.started_on, "the run keeps its start, so the before stretch grows"
    assert_equal 21, run.progress, "and it reads Day 21 of 30 the moment it is pressed"
    assert_redirected_to patterns_path(length: 14, experiment: run.id)
  end

  test "there is nothing longer than three months" do
    seed(days_back(14), flat(120))
    run = decided("working", days: 90)

    get patterns_path(experiment: run.id)
    assert_select ".experiment__action", { text: "Test for longer", count: 0 }

    post extend_run_experiment_path(run), params: { length: 14 }
    assert_equal 90, run.reload.days
    assert_equal "working", run.verdict, "and it keeps the answer it had"
  end

  test "the history is closed until the clock is pressed, and lists only what was archived" do
    seed(days_back(14), flat(120))
    kept = decided("working", state: "closed", outcome: "archived")
    decided("flat", text: "stopped early", state: "closed", outcome: "stopped", verdict: nil,
            verdict_data: nil, decided_on: nil)

    get patterns_path
    assert_select ".exp-history__toggle"
    assert_select ".exp-history__row", false

    get patterns_path(history: 1)
    assert_select ".exp-history__row", 1
    assert_select ".exp-history__head > .exp-history__title > .exp-history__text", text: kept.text
    assert_select ".exp-history__head > .exp-history__remove"
    assert_select ".exp-history__outcome", text: "It worked"
    assert_select ".exp-history__did",
                  text: "Time in range in your evenings went from 71% to 84% over two weeks."
    assert_select ".exp-history__dot--good"
  end

  test "with nothing archived there is no clock to press" do
    seed(days_back(14), flat(120))
    decided("working")

    get patterns_path

    assert_select ".exp-history__toggle", false
  end

  test "removing from the history confirms first, and then only hides" do
    seed(days_back(14), flat(120))
    run = decided("working", state: "closed", outcome: "archived")

    get patterns_path(history: 1)
    assert_select ".exp-history__remove"
    assert_select ".exp-history__confirm", false

    get patterns_path(history: 1, remove: run.id)
    assert_select ".exp-history__confirm", text: /Remove this experiment\?/
    assert_select ".exp-history__confirm .pill--danger", text: "Remove"

    assert_no_difference "Experiment.count" do
      delete experiment_path(run), params: { length: 14 }
    end

    assert run.reload.deleted_at.present?, "soft: a closed run is still a change that happened"
    assert_redirected_to patterns_path(length: 14, history: 1)

    get patterns_path(history: 1)
    assert_select ".exp-history__row", false
  end

  test "opening the history breaks the etag" do
    seed(days_back(14), flat(120))
    decided("working", state: "closed", outcome: "archived")

    get patterns_path
    etag = response.headers["ETag"]

    get patterns_path(history: 1), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success
  end

  # ---- the answer line (SPEC §7.2, §8.4.3) -----------------------------

  test "an answer waiting is announced on the diary, and not on Patterns" do
    seed(days_back(14), flat(120))
    decided("working", text: "lowering my overnight basal")

    get diary_path
    assert_select ".status-line--mint",
                  text: /Your experiment on lowering my overnight basal has an answer\./
    assert_select ".status-line--mint .status-line__cta", text: "See it"
    assert_select ".status-line--mint .status-line__mark svg"

    get patterns_path
    assert_select ".status-line--mint", false, "it points at the page you are on"
  end

  test "several answers are counted rather than listed" do
    seed(days_back(14), flat(120))
    3.times { |i| decided("working", text: "run #{i}") }

    get diary_path

    assert_select ".status-line--mint", text: /Three of your experiments have answers\./
    assert_select ".status-line--mint .status-line__cta", text: "See them"
  end

  test "opening Patterns marks them read, and the line is gone next time" do
    seed(days_back(14), flat(120))
    run = decided("working", text: "lowering my overnight basal")

    get diary_path
    assert_select ".status-line--mint"

    get patterns_path
    assert run.reload.seen_at.present?
    assert_equal run.updated_at.to_i, run.reload.updated_at.to_i,
                 "reading is not editing: `updated_at` does not move"

    get diary_path
    assert_select ".status-line--mint", false
  end

  test "an answer landing breaks the diary's etag, and the day's" do
    seed(days_back(14), flat(120))

    get diary_path
    diary_etag = response.headers["ETag"]
    get day_path(TODAY)
    day_etag = response.headers["ETag"]

    travel 1.second
    decided("working")

    get diary_path, headers: { "HTTP_IF_NONE_MATCH" => diary_etag }
    assert_response :success
    get day_path(TODAY), headers: { "HTTP_IF_NONE_MATCH" => day_etag }
    assert_response :success
  end

  test "a run still going is not an answer, and neither is one already archived" do
    seed(days_back(14), flat(120))
    Experiment.create!(text: "still going", window: "all", days: 14, started_on: TODAY,
                       source: "manual")
    decided("working", text: "already read", state: "closed", outcome: "archived",
            seen_at: Time.current)

    get diary_path

    assert_select ".status-line--mint", false
  end

  test "the answer line costs one query on a page that draws the header" do
    seed(days_back(14), flat(120))
    decided("working")

    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] if payload[:name].to_s.exclude?("SCHEMA")
    end
    get diary_path
    ActiveSupport::Notifications.unsubscribe(subscription)

    assert_operator queries.grep(/FROM "experiments"/).length, :<=, 2,
                    "one for the key, one for the line"
  end

  # ---- the default period (SPEC §8.4.4) --------------------------------

  test "a first visit opens on a fortnight, and says when it was" do
    seed(days_back(30), flat(120))
    assert_nil @user.patterns_seen_at

    get patterns_path

    assert_select ".period__label", text: "Last 2 weeks"
    assert_equal TODAY, @user.reload.patterns_seen_at.to_date
  end

  test "coming back after five weeks opens on the month that was missed" do
    seed(days_back(60), flat(120))
    @user.update_column(:patterns_seen_at, (TODAY - 35).to_time)

    get patterns_path

    assert_select ".period__label", text: "Last month"
  end

  test "coming back after three months opens on three months" do
    seed(days_back(92), flat(120))
    @user.update_column(:patterns_seen_at, (TODAY - 80).to_time)

    get patterns_path

    assert_select ".period__label", text: "Last 3 months"
  end

  test "a few days away is still a fortnight: nobody wants five days of chart" do
    seed(days_back(30), flat(120))
    @user.update_column(:patterns_seen_at, (TODAY - 5).to_time)

    get patterns_path

    assert_select ".period__label", text: "Last 2 weeks"
  end

  test "the URL always wins over the stretch since the last look" do
    seed(days_back(60), flat(120))
    @user.update_column(:patterns_seen_at, (TODAY - 35).to_time)

    get patterns_path(length: 14)

    assert_select ".period__label", text: "Last 2 weeks"
  end

  test "the diary is unaffected: it is a daily habit and opens on a fortnight" do
    seed(days_back(60), flat(120))
    @user.update_column(:patterns_seen_at, (TODAY - 80).to_time)

    get diary_path

    assert_select ".period__label", text: "Last 2 weeks"
  end

  test "the stamp is written once a day, and does not move the account's own clock" do
    seed(days_back(14), flat(120))
    was = @user.updated_at

    get patterns_path
    first = @user.reload.patterns_seen_at
    assert first.present?
    assert_equal was.to_i, @user.updated_at.to_i, "reading is not editing"

    travel 2.hours
    get patterns_path

    assert_equal first.to_i, @user.reload.patterns_seen_at.to_i,
                 "once a day is as often as the default period can change"
  end

  test "a new day writes it again" do
    seed(days_back(14), flat(120))
    get patterns_path
    first = @user.reload.patterns_seen_at

    travel 1.day
    get patterns_path

    assert_operator @user.reload.patterns_seen_at, :>, first
  end

  test "the rail's Variability tile says what it is, and no longer points at the card" do
    seed(days_back(28), flat(120))

    get patterns_path

    assert_select ".rail-tile__label[title=?]", "How much your glucose swings",
                  text: "Variability"
  end

  # ---- sensor wear is over every day that counts (SPEC §4.6) -------------

  def sensor_tile = css_select(".rail-tile").find { it.text.include?("Sensor wear") }
  def sensor_wear = sensor_tile.at_css(".rail-tile__number").text.strip

  test "an account three days old has full sensor wear and no sensor gaps" do
    seed(days_back(3), flat(120))

    get patterns_path

    assert_equal "100", sensor_wear
    assert_select ".pattern__title", { text: /We could see/, count: 0 }
  end

  test "three days of readings in a fortnight of an older account is low wear, and a sensor gaps pattern" do
    seed([ TODAY - 30 ], flat(120))
    seed(days_back(3), flat(120))

    get patterns_path

    assert_equal "21", sensor_wear
    assert_select ".rail-tile__note", text: "These numbers cover only part of the period."
    assert_select ".pattern__title", text: "We could see 21% of this period."
  end
end
