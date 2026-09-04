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

  def seed(dates, shape)
    dates.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import(shape.map { |minute, value|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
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
    assert_select ".insights .insight"
    assert_select ".section-rule span", text: "Your day, in four parts"
    assert_select ".part-tile", 4
    assert_select ".section-rule span", text: "Your week"
    assert_select ".week .week__track", 7
    assert_select ".section-rule span", text: "What your tags explain"
    assert_select ".section-rule span", text: "Hour by hour"
    assert_select ".hour-chart .chart"
  end

  test "the four parts of the day are named with their hours" do
    # afternoons run high, everything else in range
    shape = flat(120).merge((12 * 60...18 * 60).step(30).to_h { [ it, 260 ] })
    seed(days_back(14), shape)

    get patterns_path

    assert_select ".part-tile__label", text: "Night"
    assert_select ".part-tile__hours", text: "12 pm – 6 pm"
    assert_select ".part-tile--off .part-tile__note", text: "runs high"
    assert_select ".part-tile__note", text: "mostly in range", minimum: 2
  end

  test "the week has a bar per weekday and marks the ones with no data" do
    seed(days_back(3), flat(120))

    get patterns_path

    assert_select ".week__label", 7
    # A weekday with nothing in it shows no percentage at all, as the design
    # does, and its bar keeps the empty tone.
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

  test "ask about this adds the question once" do
    shape = flat(120).merge((12 * 60...18 * 60).step(30).to_h { [ it, 260 ] })
    seed(days_back(14), shape)

    get patterns_path
    ask = css_select(".insight__ask-form input[name='question[text]']").first
    assert ask.present?, "an insight with a question should offer to add it"

    assert_difference "Question.count", 1 do
      post questions_path, params: { question: { text: ask["value"] } }
    end

    get patterns_path
    assert_select ".insight__asked", text: "Added to my questions"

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
  # The design's palette: three greens, palest outward, over a warm outline.
  test "the hour-by-hour layers are the design's greens" do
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
  # The design rises each view in as you move between tabs; the diary is out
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
    assert_select ".card__body > .tldr"
    assert_select ".tldr .tldr__pill", text: "Stable"
    assert_select ".tldr .tldr__headline"
    assert_select ".tldr .tldr__facts"
    assert_select ".tldr .tldr-bar", 3
    assert_select ".tldr .tldr-bar__label", text: "Time in range"
    assert_select ".tldr .tldr-bar__label", text: "Time low"
    assert_select ".tldr .tldr-bar__label", text: "Ups and downs"
    assert_select ".section-rule span", text: "What's true right now"
  end

  test "the card leads with whatever moved furthest, and names the lows" do
    # A fortnight that ran high with a low every night, after a fortnight in
    # range: time in range moved furthest for its own threshold, so it leads,
    # and the clause says where the lows are.
    seed(days_back(14), flat(200).merge((2 * 60...4 * 60).step(30).to_h { [ it, 60 ] }))
    seed((14...28).map { TODAY - it }, flat(120))

    get patterns_path

    assert_select ".tldr__pill", text: "Change"
    assert_select ".tldr__headline",
                  text: "Less time in range than the 2 weeks before, and your lows moved to the night."
    assert_select ".tldr__facts", text: /in range, down 100 on the period before\./
    assert_select ".tldr__facts", text: /All 14 lows between midnight and six\./
  end

  test "with the sensor mostly off the card says so and shows no word" do
    # Four readings a day: the interval detector still says five minutes, so
    # sensor wear is about one percent.
    seed(days_back(14), { 0 => 120, 300 => 120, 700 => 120, 1100 => 120 })

    get patterns_path

    assert_select ".tldr"
    assert_select ".tldr__pill", false, "there is no word to say over data we did not see"
    assert_select ".tldr__headline", text: /We can't say much about this period/
    assert_select ".tldr__facts", text: "Everything below is built on the days we could see."
    assert_select ".tldr .tldr-bar", 3
  end

  test "a first period has nothing before it and says so" do
    seed(days_back(14), flat(120))

    get patterns_path

    assert_select ".tldr__pill", false
    assert_select ".tldr__headline", text: /Nothing to compare this period with yet/
    assert_select ".tldr .tldr-bar__delta", text: "—", count: 3
  end

  test "the seal is one accessible image, tinted by state" do
    seed(days_back(28), flat(120))

    get patterns_path

    assert_select ".tldr__seal-svg[role=img][aria-label=Stable]"
    assert_select ".tldr__seal-svg circle[fill=?]", "var(--ink-400)"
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

  test "the rail's Variability tile says where the card's third bar came from" do
    seed(days_back(28), flat(120))

    get patterns_path

    assert_select ".rail-tile__label[title=?]",
                  "How much your glucose swings; the same number as Ups and downs on the card",
                  text: "Variability"
  end
end
