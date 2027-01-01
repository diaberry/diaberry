require "application_system_test_case"

class ReadingPatternsTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_days
    already_on_a_phone
    sign_in_through_recovery
  end

  def seed_days
    rows = []
    (0...28).each do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      generated = Diaberry::SyntheticDay.new(date)
      generated.readings.each do |reading|
        at = midnight + reading.minute.minutes
        next if at > Time.current
        rows << { measured_at: at, value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
                  source_uid: "p-#{date}-#{reading.minute}", day: date }
      end
    end
    GlucoseReading.import(rows)
    (0...28).each { DayStat.recompute(Current.today - it, user: @user) }

    # Tag the two worst days in the fortnight, so hiding them visibly moves the
    # numbers rather than nudging a rounded percentage.
    window = Window.new(end_date: Current.today, days: 14, today: Current.today)
    @sick_days = DayStat.between(window.start_date, window.end_date)
                        .order(:pct_target).limit(2).pluck(:day)
    @sick_days.each { DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: it) }
  end

  # A pattern the synthetic days do not guarantee, planted so the tests that
  # need more than three source rows do not depend on today's date.
  def plant_overnight_lows(count)
    count.times do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import((0...3).map { |i|
        { measured_at: midnight + (150 + i * 5).minutes, value_mgdl: 55,
          source_uid: "low-#{date}-#{i}", day: date }
      })
      DayStat.recompute(date, user: @user)
    end
  end

  # A second pattern about lows, which never has a spot of its own beside the
  # first: three big boluses that ended low, among seven low nights.
  def plant_a_pattern_behind_see_more
    plant_overnight_lows(7)
    Treatment.import((0...7).map { |back|
      date = Current.today - back
      minute, units = back < 3 ? [ 60, 9.0 ] : [ 720, 2.0 ]
      { occurred_at: date.in_time_zone("UTC").beginning_of_day + minute.minutes, day: date,
        kind: "bolus", insulin: units, automatic: false, source_uid: "dose-#{date}" }
    })
  end

  test "the tab shows every section" do
    visit patterns_path

    assert_selector ".tabs a[aria-current=page]", text: "Patterns"
    assert_text "What\'s true right now"
    assert_text "Your day, in four parts"
    assert_text "Your week"
    assert_text "What your tags explain"
    assert_text "Hour by hour"
    assert_selector ".part-tile", count: 4
    assert_selector ".hour-chart g[data-median]", minimum: 20
  end

  # The M7 acceptance criterion.
  test "hiding a tag's days changes the rail" do
    visit patterns_path
    before = find(".rail-tile--tir .rail-tile__big b").text

    within(".tag-row", text: "Sick") { click_on "Hide these days" }

    assert_selector ".chip--filter", text: /Sick days hidden/
    assert_not_equal before, find(".rail-tile--tir .rail-tile__big b").text

    click_on "Show these days"

    assert_no_selector ".chip--filter"
    assert_equal before, find(".rail-tile--tir .rail-tile__big b").text
  end

  test "the hidden-days chip takes the filter back off" do
    visit patterns_path(hide: [ "Sick" ])

    find(".chip--filter").click

    assert_no_selector ".chip--filter"
  end

  test "hovering a slot reads out what is usual at that time" do
    visit patterns_path

    assert_no_selector ".chart-tip--slot", visible: true

    first("g[data-median]").hover

    assert_selector ".chart-tip--slot", visible: true
    assert_match(/\d+:\d\d (am|pm) – \d+:\d\d (am|pm)/, find(".chart-tip__time").text)
    assert_match(/usually .+ to .+/, find(".chart-tip__spread").text)
  end

  # Written by controllers/clock.js, and it has to agree with Clock to the
  # character (SPEC §4.9). The last slot runs to minute 1440, the end of the
  # day, which is the one minute the two old copies wrapped differently.
  test "a slot's hours are written exactly as the server writes a time" do
    visit patterns_path

    first("g[data-median]").hover
    assert_equal "12:00 am – 12:30 am", find(".chart-tip--slot .chart-tip__time", visible: true).text

    all(".hour-chart g[data-median]").last.hover
    assert_equal "11:30 pm – 12:00 am", find(".chart-tip--slot .chart-tip__time", visible: true).text
  end

  # 24:00 only here, where a slot runs to the end of the day (SPEC §4.9).
  test "on the 24-hour clock a slot is padded, and the last one ends at 24:00" do
    @user.update!(clock: "24h")
    visit patterns_path

    first("g[data-median]").hover
    assert_equal "00:00 – 00:30", find(".chart-tip--slot .chart-tip__time", visible: true).text

    all(".hour-chart g[data-median]").last.hover
    assert_equal "23:30 – 24:00", find(".chart-tip--slot .chart-tip__time", visible: true).text
  end

  test "full range mode changes the spread wording" do
    visit patterns_path

    click_on "Full range"

    assert_selector ".chip[aria-pressed=true]", text: "Full range"
    first("g[data-median]").hover
    assert_match(/lowest .+, highest .+/, find(".chart-tip__spread").text)
  end

  test "a weekday chip filters the chart and stays on the page" do
    visit patterns_path

    assert_selector ".chip--day[aria-pressed=true]", count: 7

    click_on "Sat"

    assert_selector ".chip--day[aria-pressed=true]", count: 6
    assert_selector ".hour-chart"
  end

  test "a delta chip explains itself" do
    visit patterns_path

    chip = first(".rail-chip__pill")
    assert chip, "Patterns should carry delta chips"

    chip.hover

    assert_selector ".rail-chip__tip", visible: true
    assert_match(/the period before/, find(".rail-chip__tip", visible: true).text)
  end

  # The question moved inside the open row, beside the days it came from
  # (SPEC §8.4.2), so the press starts by opening one. The lows are planted so
  # the test does not depend on which rules today's synthetic days happen to
  # fire — it used to skip itself when none of them carried a question.
  test "ask my clinic files the question and lands on the desk with it flashing" do
    plant_overnight_lows(4)
    visit patterns_path

    find("#pattern-low_days a.pattern__row").click
    assert_selector ".pattern__action--ask", text: "Ask my clinic"
    asked = find(".pattern__action-form input[name='question[text]']", visible: :all).value

    # The button is a plain form submit (turbo: false), so pressing it replaces
    # the document — which makes the press the one thing here that must not be
    # retried. fe76efb states the rule and keeps to it for the onboarding step,
    # but this call site kept an older rescue wrapped around the click itself:
    # the first press files the question and starts the navigation, and the
    # retries then spend their tries resolving against a document mid-swap
    # until they run out and re-raise. Resolving is idempotent, and so is
    # reading the page afterwards, so those are what get the patience.
    despite_a_document_swap { find(".pattern__action--ask", match: :first) }.click

    # The whole acknowledgement is the new row lighting up on the desk.
    despite_a_document_swap { assert_selector ".ask-row--flash" }
    assert_text "What I want to ask"
    assert_equal asked, find(".ask-row--flash .ask-row__text span").text
    assert_equal 1, Question.count
  end

  test "a question already filed navigates to the desk instead of filing it twice" do
    plant_overnight_lows(4)
    visit patterns_path
    find("#pattern-low_days a.pattern__row").click
    despite_a_document_swap { find(".pattern__action--ask", match: :first) }.click
    despite_a_document_swap { assert_selector ".ask-row--flash" }

    visit patterns_path(open: "low_days")

    assert_no_selector ".pattern__action--ask"
    find(".pattern__action--done", text: "On your appointment list").click

    assert_text "What I want to ask"
    assert_equal 1, Question.count, "navigating must not file a second copy"
  end

  test "ignore takes the row away, and it is still away after a reload" do
    plant_overnight_lows(4)
    visit patterns_path

    assert_selector "#pattern-low_days"
    find("#pattern-low_days a.pattern__row").click
    despite_a_document_swap { find(".pattern__action--ignore") }.click

    despite_a_document_swap { assert_no_selector "#pattern-low_days" }
    assert_selector ".pattern", minimum: 1, wait: 5

    visit patterns_path
    assert_no_selector "#pattern-low_days"
    assert_equal [ [ "low_days", "night" ] ], PatternMute.pluck(:rule, :subject)
  end

  test "a row's dot and arrow are level with the first line of its title" do
    plant_overnight_lows(4)
    visit patterns_path

    [ 1280, 390 ].each do |width|
      resize_to [ width, 900 ]
      off = page.evaluate_script(<<~JS)
        [...document.querySelectorAll("a.pattern__row")].flatMap(row => {
          const title = row.querySelector(".pattern__title"), box = title.getBoundingClientRect()
          const middle = box.top + parseFloat(getComputedStyle(title).lineHeight) / 2
          return [".pattern__dot", ".pattern__caret svg"].map(part => {
            const r = row.querySelector(part).getBoundingClientRect()
            return Math.abs(r.top + r.height / 2 - middle)
          })
        })
      JS
      assert_operator off.length, :>, 0
      assert off.all? { it < 1 }, "off by #{off.inspect} at #{width}px"
    end
  end

  # The rest of the patterns wait behind one line (SPEC §8.4.2). Opening and
  # shutting it, and a row inside it, happen without the page going to the top.
  test "see more opens the rest in place, a row in it opens, and see less shuts it" do
    plant_a_pattern_behind_see_more
    visit patterns_path
    assert_link "See more"
    spots = all(".pattern").map { it[:id] }
    page.execute_script("window.stillHere = true")

    click_on "See more"
    assert_selector "[data-accordion-key=patterns-more] .pattern", minimum: 1
    assert_equal spots, all(".pattern").first(spots.length).map { it[:id] }

    row = first("[data-accordion-key=patterns-more] a.pattern__row")
    id = row.find(:xpath, "..")[:id]
    row.click
    assert_selector "##{id}.is-open .source-row", minimum: 1
    assert_selector "[data-accordion-key=patterns-more]"

    # The row's days are still growing, and "See less" is under them.
    settle_motion
    click_on "See less"
    # Folded to nothing counts as gone, and the swap is still to come: the link
    # turning back is what says it landed.
    assert_link "See more"
    assert_no_selector "[data-accordion-key=patterns-more]"
    assert_equal spots, all(".pattern").map { it[:id] }
    assert_no_selector ".pattern__sources"
    assert page.evaluate_script("window.stillHere"), "the document was never swapped"
  end

  test "an ignored row leaves its spot empty, and the others where they were" do
    plant_a_pattern_behind_see_more
    visit patterns_path(open: "low_days")
    others = all(".pattern").map { it[:id] } - [ "pattern-low_days" ]
    assert_operator others.length, :>=, 1

    despite_a_document_swap { find(".pattern__action--ignore") }.click

    despite_a_document_swap { assert_no_selector "#pattern-low_days" }
    assert_equal others, all(".pattern").map { it[:id] }
    assert_link "See more"
  end

  # The card sits over the plot and a line marks the slot, as on the day's
  # charts. It used to float above the whole block, over the weekday filter.
  test "hovering a slot marks it and reads it out" do
    visit patterns_path
    assert_selector ".hour-chart"

    all(".hour-chart g[data-median]")[20].hover

    assert_selector ".chart-tip--slot", visible: true
    assert_no_selector ".hour-chart line.chart-crosshair[hidden]", visible: :all
    assert_match(/\d+:\d\d (am|pm) – \d+:\d\d (am|pm)/,
                 find(".chart-tip--slot .chart-tip__time", visible: true).text)

    find(".tabs a", match: :first).hover
    assert_no_selector ".chart-tip--slot", visible: true
  end

  # A finger enters nothing: the first touch captures the pointer, so every
  # later move belongs to the slot the drag started in and pointerenter fires
  # once. On a phone the chart is read by looking up the slot under the finger,
  # and the card that answers is a bar across the top of the plot.
  test "on a phone a finger dragging the hour chart reads a slot out" do
    resize_to PHONE
    visit patterns_path
    assert_selector ".hour-chart"

    drag_across(".hour-chart", 0.62)

    tip = find(".chart-tip--slot", visible: true)
    assert_match(/\d+:\d\d (am|pm) – \d+:\d\d (am|pm)/, tip.find(".chart-tip__time").text)
    assert_match(/\d/, tip.find(".chart-tip__value").text)
  end

  # The plot is inset for axis numbers a phone does not draw, so it stopped
  # short of the card on both sides. Its edges are Monday's and Sunday's.
  test "on a phone the hour chart runs from Monday's edge to Sunday's" do
    resize_to PHONE
    visit patterns_path
    assert_selector ".hour-chart"

    edges = page.evaluate_script(<<~JS)
      (() => {
        const plot = document.querySelector(".hour-chart svg rect").getBoundingClientRect()
        const days = [ ...document.querySelectorAll(".chart-days .chip--day") ]
        return { plotLeft: plot.left, plotRight: plot.right,
                 mon: days[0].getBoundingClientRect().left,
                 sun: days.at(-1).getBoundingClientRect().right,
                 label: document.querySelector(".hour-chart + .chart-hours span").getBoundingClientRect().left }
      })()
    JS

    assert_in_delta edges["mon"], edges["plotLeft"], 1.5
    assert_in_delta edges["sun"], edges["plotRight"], 1.5
    assert_in_delta edges["label"], edges["plotLeft"], 1.5, "the first time label sits at the plot's edge"
  end

  # These fields are sized for onboarding's page; inside a 260px popover the
  # three of them came to 298 and the year hung out of the side.
  test "the date of birth fits inside its popover" do
    Current.user.update!(date_of_birth: Date.new(2001, 3, 14))
    visit profile_path

    find(".chip-editor .chip", match: :first).click

    fits = page.evaluate_script(<<~JS)
      (() => {
        const pop = document.querySelector(".chip-editor .popover").getBoundingClientRect()
        const year = document.querySelector(".chip-editor .input--year").getBoundingClientRect()
        return { popRight: pop.right, fieldRight: year.right, popLeft: pop.left,
                 fieldLeft: document.querySelector(".chip-editor .input--num").getBoundingClientRect().left }
      })()
    JS

    assert_operator fits["fieldRight"], :<=, fits["popRight"]
    assert_operator fits["fieldLeft"], :>=, fits["popLeft"]
  end
  # The second chip on the row is well right of the card's left edge, and its
  # panel used to open from there and run off the side of a phone.
  test "on a phone the diagnosed panel opens inside the screen" do
    Current.user.update!(date_of_birth: Date.new(1999, 3, 14))
    resize_to PHONE
    visit profile_path
    # `visit` returns before the page has drawn its chips, and the script below
    # reads the second one.
    assert_selector ".chip-editor", minimum: 2
    # A browser window will not go narrower than about 500px, so the chip is
    # moved along its row until its panel would run off the side.
    page.execute_script(<<~JS)
      const chips = document.querySelectorAll(".chip-editor")[1].parentElement
      chips.style.paddingLeft = `${document.documentElement.clientWidth - 160}px`
    JS

    all(".chip-editor")[1].find(".chip").click
    assert_selector ".chip-editor .popover", visible: true

    box = page.evaluate_script(<<~JS)
      (() => {
        const pop = [ ...document.querySelectorAll(".chip-editor .popover") ].find((el) => !el.hidden)
        const rect = pop.getBoundingClientRect()
        return { left: rect.left, right: rect.right, room: document.documentElement.clientWidth }
      })()
    JS

    assert_operator box["left"], :>=, 0
    assert_operator box["right"], :<=, box["room"] - 8, "the panel sits clear of the screen edge: #{box}"
  end

  # The same treatment the ask field got: a field and the button beside it are
  # one height, not 49px against 33.
  test "the tag field and its button match, in settings too" do
    visit profile_path

    heights = page.evaluate_script(<<~JS)
      (() => {
        const row = [...document.querySelectorAll(".field-row")]
          .find(r => r.querySelector("input[name='tag[name]']"))
        const h = e => e.getBoundingClientRect().height
        return { input: h(row.querySelector(".input")), add: h(row.querySelector(".pill")) }
      })()
    JS

    assert_in_delta heights["input"], heights["add"], 2
  end

  private

  # One finger, put down inside the element and moved along it. Synthesized in
  # the page rather than driven through the browser: Chrome only sends touch
  # events with device emulation on, and turning that on made unrelated tests
  # fail at random (see resize_to).
  def drag_across(selector, fraction)
    page.execute_script(<<~JS, selector, fraction)
      const target = document.querySelector(arguments[0])
      const box = target.getBoundingClientRect()
      const clientX = box.left + box.width * arguments[1]
      const clientY = box.top + box.height / 2
      const touch = new Touch({ identifier: 1, target, clientX, clientY })
      for (const kind of ["touchstart", "touchmove"]) {
        target.dispatchEvent(new TouchEvent(kind, {
          touches: [ touch ], targetTouches: [ touch ], changedTouches: [ touch ],
          bubbles: true, cancelable: true
        }))
      }
    JS
  end

  # ---- the TLDR card (SPEC §8.4.1) -------------------------------------

  test "the card answers how the period went in one word and one line of numbers" do
    visit patterns_path

    assert_selector ".tldr"
    assert_includes [ "IMPROVEMENT", "STABLE", "CHANGE" ], find(".tldr__pill").text
    assert_selector ".tldr__headline", text: /the 2 weeks before/
    assert_equal [ "in range", "high", "low" ], all(".tldr-part__label").map(&:text)
    assert all(".tldr-part__value").all? { it.text.end_with?("%") }
  end

  # The day bar is the rail's tile's stand-in: it shows exactly where the rail
  # has dropped to the bottom of the page (the `.layout` query in app.css), and
  # nowhere else. A phone is the second case.
  test "the card draws the day bar only when the rail is not beside it" do
    resize_to [ 1280, 900 ]
    visit patterns_path
    assert_selector ".rail-tile--tir", visible: :visible
    assert_no_selector ".tldr__day", visible: :visible

    resize_to [ 820, 900 ]
    visit patterns_path
    assert_selector ".tldr__day", visible: :visible
    assert_equal 3, all(".tldr__day rect", visible: :all).length
  end

  # The card lays out by its own width (a container query), so the same window
  # that gives it 780px with the rail below gives it 530px with the rail beside
  # it. With the seal beside the words that left the longest sentence under
  # 360px and a third line; below 640px the seal becomes a row of its own and
  # the sentence has the whole card.
  test "the longest headline takes two lines at every desktop width, and the seal steps aside when it must" do
    cmps = [ "the 2 weeks before", "the month before", "the 3 months before" ]
    times = [ 30, 60, 90, 150, 600, 1000, 1400 ].map { Insights::Words.duration(it) }
    sentences = Insights::Tldr::LEAD_KEYS.product(cmps, times).map do |key, cmp, time|
      I18n.t("patterns.tldr.lead.#{key}", cmp: cmp, time: time)
    end.uniq.max_by(5, &:length).map { ApplicationController.helpers.tldr_headline(it) }

    visit patterns_path
    assert_selector ".tldr__headline"

    [ 860, 900, 960, 1020, 1100, 1200, 1280, 1440 ].each do |width|
      resize_to [ width, 900 ]
      wait_for_window_width width
      lines = page.evaluate_script(<<~JS, sentences)
        (function(list) {
          var el = document.querySelector(".tldr__headline");
          var height = parseFloat(getComputedStyle(el).lineHeight);
          return Math.max.apply(null, list.map(function(text) {
            el.textContent = text;
            return Math.round(el.getBoundingClientRect().height / height);
          }));
        })(arguments[0]);
      JS
      assert_operator lines, :<=, 2, "#{width}px: the longest sentence takes #{lines} lines"
    end

    resize_to [ 900, 900 ]
    assert_pill_position "static", "narrow: the word beside a small medal"
    resize_to [ 1280, 900 ]
    assert_pill_position "absolute", "wide: the word on the seal"
  end

  # ---- every grey line on the card takes two lines at most ----------------

  # The eight the design was measured at, and the card on a 375, a 390 and a
  # 412px phone, which is the screen less 34px of margin each side (307, 322
  # and 344). Under 300px, the card on a 320 or a 360px phone, a few sentences
  # still take a third line (SPEC §8.4.1).
  CARD_WIDTHS = [ 300, 307, 322, 340, 344, 390, 480, 560, 640, 760, 900 ].freeze

  # A name of exactly `length` characters, built of the kind of words a city or
  # a setting is called by.
  def name_of(length)
    text = +""
    %w[Santiago Compostela Mountain Williams Saint Petersburg].cycle do |word|
      room = length - text.length - (text.empty? ? 0 : 1)
      break if room <= 0
      text << (text.empty? ? "" : " ") << word[0, room]
    end
    text
  end

  # The sentences the card's grey lines can say, worst cases first: each
  # `[kind, [sentence, ...]]` is one line as the view builds it.
  def grey_line_cases
    t = ->(key, **vars) { I18n.t("patterns.tldr.#{key}", **vars) }
    goal = ->(n) { t.("safety.goal", goal: n) }
    lines = []

    [ [ "3.0", "mmol/L" ], [ "54", "mg/dL" ] ].each do |limit, unit|
      lines << [ t.("safety.vlow", pct: 99, limit: limit, unit: unit), goal.(Insights::Thresholds::TLDR_VLOW_GOAL) ]
      lines << [ t.("facts.none", low: limit == "3.0" ? "3.9" : "70", unit: unit) ]
    end
    lines << [ t.("safety.low", pct: 99), goal.(Insights::Thresholds::TLDR_LOW_GOAL) ]

    Insights::Context::DAY_WINDOWS.product(Clock::ALL).each do |part, format|
      from, to = Clock.hour_pair(part[:from], part[:to], format: format)
      where = { from: from, to: to }
      lines << [ t.("facts.one", **where) ]
      lines << [ t.("facts.both", **where) ]
      [ "three", "twelve", "13", "100" ].each { lines << [ t.("facts.all", n: it, **where) ] }
      [ [ "Two", "three" ], [ "Eleven", "twelve" ], [ "13", "100" ], [ "99", "100" ] ].each do |k, n|
        lines << [ t.("facts.some", k: k, n: n, **where) ]
      end
    end

    # Lows spread through the day name no part, so they have no hours to vary.
    [ "two", "three", "twelve", "13", "100" ].each { lines << [ t.("facts.spread", n: it) ] }

    [ "the day before", "the week before", "the 2 weeks before", "the month before",
      "the 3 months before", "the 200 days before" ].each do |cmp|
      period = cmp.delete_prefix("the ").delete_suffix(" before")
      lines << [ t.("cant_compare.few_days", count: 6, n: "six") ]
      lines << [ t.("cant_compare.sensor_this", off: 100, period: period) ]
      lines << [ t.("cant_compare.nothing_before", cmp: cmp) ]
      lines << [ t.("cant_compare.sensor_before", cmp: cmp) ]
      [ [ 6, "six" ], [ 1, "one" ], [ 100, "100" ] ].each do |count, n|
        # As the card says it: one unit (`Insights::Tldr#reason_sentences`).
        lines << [ "#{t.('cant_compare.few_days_before.has', count: count, n: n, cmp: cmp)} " \
                   "#{t.('cant_compare.few_days_before.needs', need: 'seven')}" ]
      end
    end

    lines.map { |sentences| [ "facts", ApplicationController.helpers.tldr_sentences(sentences) ] }
  end

  # The notes line, one sentence, at each step of the ladder and at exactly the
  # longest the ladder lets through.
  def notes_line_cases
    includes = ->(things) { I18n.t("patterns.tldr.notes.includes", things: things) }
    note = ->(key, **vars) { I18n.t("patterns.tldr.notes.#{key}", **vars) }
    max = Insights::Thresholds::NOTES_MAX_CHARS
    sentences = []

    trip = ->(city) { includes.(note.("trip", count: 1, city: city, dates: "10–14 Oct")) }
    sentences << trip.(name_of(max - trip.("").length))
    change = ->(name) { includes.(note.("therapy", count: 1, name: name, date: "14 Sep")) }
    sentences << change.(name_of(max - change.("").length))
    # An app switch names two apps from the short list the Therapy sheet knows.
    sentences << includes.(note.("switched", from: "AndroidAPS", to: "Trio", date: "14 Sep"))

    # Dates alone and counts alone: every combination, the longest few that
    # the ladder would let through in that form.
    dates = [ "26 Jul – 3 Aug", "28 Dec 2025 – 3 Jan", "26 Jul 2025 – 3 Aug 2025" ]
    counts = [ [ 1, "one" ], [ 2, "two" ], [ 12, "twelve" ], [ 13, "13" ] ]
    forms = { dates: [], counts: [] }
    dates.each do |range|
      counts.product(counts).each do |(trips, trips_n), (changes, changes_n)|
        forms[:dates] << includes.([ note.("trip_dates", count: trips, n: trips_n, dates: range),
                                      note.("therapy_dates", count: changes, n: changes_n, date: range, dates: range) ].to_sentence)
      end
    end
    counts.product(counts).each do |(trips, trips_n), (changes, changes_n)|
      forms[:counts] << includes.([ note.("trip_count", count: trips, n: trips_n),
                                     note.("therapy_count", count: changes, n: changes_n) ].to_sentence)
    end
    sentences += forms[:dates].select { it.length <= max }.max_by(4, &:length)
    sentences += forms[:counts].max_by(2, &:length)

    sentences.map { [ "notes", ERB::Util.h(it) ] }
  end

  test "every grey line on the card takes two lines at most, at every card width" do
    resize_to [ 1280, 900 ]
    visit patterns_path
    assert_selector ".tldr__text"

    notes = notes_line_cases
    max = Insights::Thresholds::NOTES_MAX_CHARS
    lengths = notes.map { Nokogiri::HTML.fragment(it.last).text.length }
    assert_equal [ max, max ], lengths.first(2), "a trip and a change at the longest the ladder lets through"
    assert_operator lengths.max, :<=, max, "and nothing longer"

    cases = grey_line_cases + notes
    assert_operator cases.length, :>, 100, "the worst cases were built"

    failures = CARD_WIDTHS.flat_map do |width|
      over = page.evaluate_script(<<~JS, width, cases)
        (function(width, cases) {
          var card = document.querySelector(".tldr");
          card.style.width = width + "px";
          var text = card.querySelector(".tldr__text");
          var over = [];
          cases.forEach(function(entry) {
            var el = document.createElement("span");
            el.className = entry[0] === "notes" ? "tldr__notes" : "tldr__facts";
            text.appendChild(el);
            el.textContent = "x";
            var one = el.getBoundingClientRect().height;
            el.innerHTML = entry[1];
            var lines = Math.round(el.getBoundingClientRect().height / one);
            if (lines > 2) over.push(lines + " lines: " + el.textContent);
            text.removeChild(el);
          });
          card.style.width = "";
          return over;
        })(arguments[0], arguments[1]);
      JS
      over.map { "#{width}px, #{it}" }
    end

    assert_empty failures
  end

  test "the word of a steady period at goal is green on a phone, and is otherwise the grey it was" do
    resize_to PHONE
    visit patterns_path
    assert_selector ".tldr__pill"

    plain, goal, grey, green = page.evaluate_script(<<~JS)
      (function() {
        var card = document.querySelector(".tldr");
        var pill = card.querySelector(".tldr__pill");
        var probe = document.createElement("span");
        document.body.appendChild(probe);
        var colour = function(value) { probe.style.color = value; return getComputedStyle(probe).color; };
        card.className = "tldr tldr--stable";
        var plain = getComputedStyle(pill).color;
        card.className = "tldr tldr--stable tldr--goal";
        var goal = getComputedStyle(pill).color;
        var result = [plain, goal, colour("var(--ink-500)"), colour("var(--green-700)")];
        document.body.removeChild(probe);
        return result;
      })();
    JS

    assert_equal grey, plain
    assert_equal green, goal
    assert_not_equal plain, goal
  end

  test "on a phone the word sits beside a small medal, above a sentence that runs the full width" do
    resize_to PHONE
    visit patterns_path

    card = find(".tldr")
    pill = find(".tldr__pill")
    headline = find(".tldr__headline")

    assert_equal "static", pill.native.css_value("position")
    assert_operator pill.native.location.y, :<, headline.native.location.y
    assert_operator card.native.size.width - headline.native.size.width, :<=, 40,
                    "the sentence has the card's width, less its padding"
    assert_selector ".tldr__day", visible: :visible
  end

  test "the card sits above the pattern list and carries no section header" do
    visit patterns_path

    card = find(".tldr")
    rule = all(".section-rule").first

    assert_operator card.native.location.y, :<, rule.native.location.y
    assert_equal "What's true right now", rule.text
  end

  test "the card and the rail agree on time in range" do
    visit patterns_path

    assert_equal "#{find('.rail-tile--tir .rail-tile__big b').text}%",
                 first(".tldr-part__value").text
  end

  # ---- what's true right now (SPEC §8.4.2) -----------------------------

  test "opening a pattern shows the days behind it, and one lands on the day" do
    visit patterns_path

    assert_selector ".pattern", minimum: 1
    assert_no_selector ".pattern__sources"

    first(".pattern__row").click

    assert_selector ".pattern__sources"
    assert_selector ".source-row", minimum: 1
    assert_selector ".pattern__lead"
    # Not the counterweight: on a seeded fortnight the top pattern's lever
    # often cannot fire, and then the grey line is the body and is not drawn
    # twice. Both of its cases are asserted by string in the integration test.
    assert_selector ".pattern__actions"

    # The row's own href says which day it claims to be about, so that is what
    # the landing is checked against — not the date's spelling, which the row
    # abbreviates ("Sat 5 Sep") and the day page writes out in full.
    row = first(".source-row")
    date = row[:href][%r{/days/(\d{4}-\d{2}-\d{2})}, 1]
    assert date.present?, "a source row links to a day"
    row.click

    assert_current_path(%r{\A/days/#{date}})
    assert_text "Glucose"
  end

  test "only one pattern is open at a time" do
    plant_overnight_lows(9)
    visit patterns_path

    ids = all(".pattern").select { it.has_css?("a.pattern__row") }.map { it[:id] }
    assert_operator ids.length, :>=, 2

    find("##{ids.first} a.pattern__row").click
    assert_selector ".pattern.is-open", count: 1
    assert_selector "##{ids.first}.is-open"

    # The first one growing pushes this one down the page, so the press waits
    # for it to stop moving — a click dispatched mid-slide lands where the row
    # was, not where it is.
    settle_motion
    find("##{ids.last} a.pattern__row").click
    assert_selector ".pattern.is-open", count: 1
    assert_selector "##{ids.last}.is-open"
  end

  test "the rest of the days come out in place" do
    plant_overnight_lows(9)
    visit patterns_path

    find("#pattern-low_days a.pattern__row").click
    assert_selector ".source-row", count: 3, wait: 5
    assert_selector ".source-more__link", text: "See those too"
    behind = find(".source-more .source-more__count").text[/\d+/].to_i
    assert_operator behind, :>=, 1

    find(".source-more .source-more__link").click

    assert_selector ".source-row", count: 3 + behind
    assert_no_selector ".source-more"
  end

  # ---- what I'm trying (SPEC §8.4.3) -----------------------------------

  test "starting one shows the status line and the running row" do
    visit patterns_path
    assert_selector ".exp-pitch"

    find(".exp-pitch .pill--primary").click
    assert_selector ".exp-form"

    fill_in "experiment[text]", with: "splitting the dinner bolus 60/40"
    # The chips clicked are the chips shown: the green leaves the opening
    # choice and lands on the click, rather than the radio moving unseen.
    shade = ->(chip) { evaluate_script(<<~JS) }
      getComputedStyle([...document.querySelectorAll("label.exp-chip")]
        .find(l => l.textContent.trim() === #{chip.to_json})).backgroundColor
    JS
    chosen = shade["the whole day"]
    assert_equal chosen, shade["2 weeks"]
    find("label.exp-chip", text: "evenings").click
    find("label.exp-chip", text: "1 month").click
    # The chips fade between shades, so this waits for the fade to land.
    page.document.synchronize do
      shades = [ "evenings", "1 month", "the whole day", "2 weeks" ].map(&shade)
      raise Capybara::ExpectationNotMet, shades.inspect unless shades.map { it == chosen } == [ true, true, false, false ]
    end
    click_on "Start experiment"

    assert_selector ".experiment-line", text: /Experiment started\./
    assert_no_selector ".experiment-line__link", text: "See it in Patterns"
    assert_selector ".experiment__badge", text: "EXPERIMENT RUNNING"
    assert_selector ".experiment__text", text: "splitting the dinner bolus 60/40"
    assert_selector ".experiment__meta", text: /Day 1 of 30 · watching your evenings until/
    # The invitation goes once it has been accepted.
    assert_no_selector ".exp-pitch"

    run = Experiment.sole
    assert_equal "evenings", run.window
    assert_equal 30, run.days
  end

  test "the field cycles ideas until something is typed into it" do
    visit patterns_path(experiment: "new")

    hint = find(".exp-form__hint")
    assert_includes Patterns::ExperimentForm.new.ideas, hint.text
    assert hint.visible?

    fill_in "experiment[text]", with: "a walk after dinner"

    assert_no_selector ".exp-form__hint", visible: true
  end

  test "an empty field cannot start a run" do
    visit patterns_path(experiment: "new")
    click_on "Start experiment"

    assert_selector ".exp-form", wait: 5
    assert_equal 0, Experiment.count
  end

  test "editing a run keeps its row open" do
    Experiment.create!(text: "a walk after dinner", window: "evenings", days: 14,
                       started_on: Current.today, source: "manual")
    visit patterns_path

    find(".experiment__row").click
    assert_selector ".experiment__actions"
    click_on "Edit it"

    # Wait for the real render rather than Turbo's cached preview of it: the
    # preview carries an input too, and filling that one fills a field about to
    # be thrown away.
    assert_selector ".experiment .exp-form input[name='experiment[text]']"
    assert_no_selector ".experiment__actions"
    fill_in "experiment[text]", with: "two walks after dinner"
    click_on "Save the change"

    assert_selector ".experiment.is-open", count: 1
    assert_selector ".experiment__text", text: "two walks after dinner"
    assert_no_selector ".experiment .exp-form"
  end

  test "stopping a run takes it away everywhere" do
    Experiment.create!(text: "a walk after dinner", window: "evenings", days: 14,
                       started_on: Current.today, source: "manual")
    visit patterns_path

    find(".experiment__row").click
    despite_a_document_swap { find(".experiment__action--quiet") }.click

    despite_a_document_swap { assert_no_selector ".experiment__row" }
    assert_selector ".exp-pitch"
    assert_equal "stopped", Experiment.sole.outcome
  end

  test "the status line takes itself away" do
    visit patterns_path(experiment: "new")
    fill_in "experiment[text]", with: "a walk after dinner"
    # The card brings itself onto the screen, and the button moves with it.
    settle_motion
    click_on "Start experiment"

    assert_selector ".experiment-line"
    # The two values the Stimulus controller reads are the two the CSS uses.
    line = find(".experiment-line")
    assert_equal "4600", line["data-fade-out-after-value"]
    assert_equal "4980", line["data-fade-out-gone-value"]
  end

  def archived_run(text: "a walk after dinner", verdict: "working", **overrides)
    Experiment.create!({ text: text, window: "evenings", days: 14,
                         started_on: Current.today - 20, source: "manual",
                         verdict: verdict, decided_on: Current.today - 6,
                         verdict_data: { "verdict" => verdict, "before_pct" => 71.0,
                                         "since_pct" => 84.0, "delta" => 13.0,
                                         "ci_low" => 11.0, "ci_high" => 15.0,
                                         "ahead_pct" => 99, "before_days" => 14,
                                         "since_days" => 14, "coverage_before" => 100,
                                         "coverage_since" => 100 } }.merge(overrides))
  end

  test "try an experiment from a pattern lands with its own window chosen" do
    plant_overnight_lows(4)
    visit patterns_path

    find("#pattern-low_days a.pattern__row").click
    assert_selector ".pattern__actions"
    # The pitch offers one too; this is the pattern's own.
    find(".pattern__actions a", text: "Try an experiment").click

    assert_selector ".exp-form"
    assert_selector ".exp-chip.is-on span", text: "nights"
    assert_selector ".exp-chip.is-on span", text: "2 weeks"
    # There is no anchor to scroll to any more — the tab answers inside its own
    # frame, and a fragment never survives one (§8.5). What matters is the
    # property the anchor was there for: the card is on the screen rather than
    # below the fold, where the tap would have looked like it did nothing.
    settle_motion
    seen = page.evaluate_script(<<~JS)
      (() => { const box = document.querySelector(".exp-form").getBoundingClientRect()
        return { top: Math.round(box.top), fold: window.innerHeight } })()
    JS
    assert_operator seen["top"], :>=, 0, "the card is above the viewport"
    assert_operator seen["top"], :<, seen["fold"], "the card is below the fold"

    fill_in "experiment[text]", with: "lowering my overnight basal"
    click_on "Start experiment"

    assert_selector ".experiment__badge", text: "EXPERIMENT RUNNING"
    run = Experiment.sole
    assert_equal "pattern", run.source
    assert_equal "low_days", run.pattern_rule
    assert_equal "nights", run.window
  end

  test "a run with an answer opens, and archiving moves it into the history" do
    archived_run
    visit patterns_path

    assert_selector ".experiment__badge", text: "IT WORKED"
    assert_selector ".experiment__meta",
                    text: "Time in range in your evenings went from 71% to 84% over two weeks."
    assert_selector ".experiment__bar", count: 2
    # Nothing archived yet, so there is no clock to press.
    assert_no_selector ".exp-history__toggle"

    find(".experiment__row").click
    assert_selector ".experiment__actions"
    despite_a_document_swap { find(".experiment__action", text: "Archive it") }.click

    despite_a_document_swap { assert_no_selector ".experiment__row" }
    assert_selector ".exp-history__toggle"
    assert_equal "archived", Experiment.sole.outcome
  end

  test "the history opens on the clock, and a row can be removed after the confirm" do
    archived_run(state: "closed", outcome: "archived")
    visit patterns_path

    find(".exp-history__toggle").click
    assert_selector ".exp-history__row", count: 1
    assert_text "a walk after dinner"
    assert_text "It worked"

    find(".exp-history__remove", visible: :all).click
    assert_text "Remove this experiment?"
    despite_a_document_swap { find(".exp-history__confirm .pill--danger") }.click

    despite_a_document_swap { assert_no_selector ".exp-history__row" }
    assert Experiment.sole.deleted_at.present?, "hidden, not destroyed"
    assert_equal 1, Experiment.count
  end

  test "testing for longer puts the run back in progress" do
    archived_run(verdict: "coin_toss")
    visit patterns_path

    find(".experiment__row").click
    despite_a_document_swap { find(".experiment__action", text: "Test for longer") }.click

    despite_a_document_swap { assert_selector ".experiment__badge", text: "EXPERIMENT RUNNING" }
    assert_selector ".experiment__meta", text: /of 30 · watching your evenings/
    assert_equal 30, Experiment.sole.days
    assert_nil Experiment.sole.verdict
  end

  test "a sparkline is drawn per source row, with the band behind it" do
    visit patterns_path
    first(".pattern__row").click

    assert_selector ".pattern__sources"
    # After it has finished growing: a row still clipped by the reveal is not a
    # visible row, and Capybara counts what is visible.
    settle_motion
    rows = all(".source-row").length

    assert_equal rows, all(".source-row .spark", visible: :all).length
    assert_equal rows, all(".source-row .spark rect", visible: :all).length
  end

  # ---- the tab answers in place (SPEC §8.4) ---------------------------

  # Every press on this tab was a whole-page visit to a different URL, so the
  # tab went back to the top for each one (user report: "when i click on the
  # patterns it scrolls to the top again like a refresh happened").
  test "opening a claim leaves the page where it is, and grows its days" do
    plant_overnight_lows(4)
    visit patterns_path
    page.execute_script("window.scrollTo(0, 300)")
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 0, "the page never scrolled, so it cannot say it stayed"

    watch_height(".pattern__sources")
    find("#pattern-low_days a.pattern__row").click
    assert_selector ".pattern__sources"
    sleep 0.6

    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 2
    assert_equal "/patterns", URI.parse(page.current_url).path
    grew_through_the_middle "the days appeared at full height"
  end

  # The detail used to sit beside the claim when it was short and drop under it
  # when it was long, so no two rows in the list were built the same way
  # (user report: "can we move all down? so everytihng looks the same no matter the
  # length of a descirption per pattern").
  test "a claim's detail sits under it, however short it is" do
    visit patterns_path

    rows = page.evaluate_script(<<~JS)
      [ ...document.querySelectorAll(".pattern") ].flatMap((row) => {
        const title = row.querySelector(".pattern__title")
        const body = row.querySelector(".pattern__body")
        if (!body) return []
        const t = title.getBoundingClientRect(), b = body.getBoundingClientRect()
        return [ { left: Math.round(b.left - t.left), below: Math.round(b.top - t.bottom) } ]
      })
    JS

    assert_operator rows.length, :>=, 2, "one row proves nothing about the second"
    rows.each do |row|
      assert_equal 0, row["left"], "the detail is indented from its claim"
      assert_operator row["below"], :>=, 0, "the detail is beside its claim, not under it"
    end
  end

  # `data-turbo="false"` on the card's form switched Turbo off for everything
  # inside it, and Cancel is a link inside the form — so cancelling an edit
  # reloaded the whole page, and so did saving one (user report: "when i press edit
  # and cancel it also jumps to the top... also when I do edit and save").
  test "editing a run leaves the page where it is, cancelled or saved" do
    Experiment.create!(text: "a running one", window: "all", days: 14, source: "manual",
                       started_on: Current.today - 3, state: "running")
    visit patterns_path
    page.execute_script("window.scrollTo(0, 600)")
    settle_motion
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 400, "the page has to be scrolled to fall from"

    find(".experiment__row").click
    assert_selector ".experiment__open"
    settle_motion
    click_on "Edit"
    assert_selector ".exp-form"
    settle_motion

    click_on "Cancel"
    assert_no_selector ".exp-form"
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 2

    click_on "Edit"
    assert_selector ".exp-form"
    settle_motion
    fill_in "experiment[text]", with: "an edited one"
    click_on "Save"

    assert_no_selector ".exp-form"
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 2
    assert_equal "an edited one", Experiment.sole.text
  end

  # The card grew into place and then vanished in one frame, because nothing
  # told `accordion` which panel Cancel was shutting (user report: "when I click try
  # experiment the screen nicely expands... but when I press cancel it jumps
  # back with no animation").
  test "the create card collapses when it is cancelled" do
    visit patterns_path

    watch_height(".exp-form__slot")
    click_on "Try an experiment"
    assert_selector ".exp-form"
    sleep 0.6
    grew_through_the_middle "the card appeared at full height"

    watch_height(".exp-form__slot")
    click_on "Cancel"
    assert_no_selector ".exp-form"
    sleep 0.6
    grew_through_the_middle "the card vanished in one frame"
  end

  # Both presses were visits: the card waited a round trip to open, and Cancel
  # folded it onto an empty gap where the button had been until the answer
  # brought the button back — seconds of nothing over mobile data. The blank
  # card is in the page now, so neither asks the server anything.
  test "the create card opens and cancels without a visit" do
    Experiment.create!(text: "a running one", window: "all", days: 14, source: "manual",
                       started_on: Current.today - 3, state: "running")
    visit patterns_path
    # Time machine is fetched by itself once the page is there.
    assert_selector "#time-machine .tm-view"
    page.execute_script(<<~JS)
      window.visits = 0
      document.addEventListener("turbo:before-fetch-request", () => window.visits++)
    JS

    click_on "Try an experiment"
    assert_selector ".exp-form"
    assert_no_selector ".exp-slim"
    fill_in "experiment[text]", with: "something half typed"

    click_on "Cancel"
    assert_selector ".exp-slim a", text: "Try an experiment"
    assert_no_selector ".exp-form"
    assert_equal 0, page.evaluate_script("window.visits")

    click_on "Try an experiment"
    assert_equal "", find_field("experiment[text]").value, "a second open is a fresh card"
  end

  # And when it is *saved*. That press used to break out to `_top`, because
  # "Experiment started" is drawn above the card and a frame render would have
  # thrown the line away — so the card snapped shut and the page went to the
  # top with it. The line rides into the frame as a stream now, and the card
  # collapses before the new run's row lands (SPEC §8.4.3).
  test "the create card collapses when it is saved, and the page stays put" do
    Experiment.create!(text: "a running one", window: "all", days: 14, source: "manual",
                       started_on: Current.today - 3, state: "running")
    visit patterns_path
    page.execute_script("window.scrollTo(0, 600)")
    settle_motion

    click_on "Try an experiment"
    assert_selector ".exp-form"
    settle_motion
    assert_operator page.evaluate_script("Math.round(window.scrollY)"), :>, 200,
                    "the page has to be scrolled to fall from"

    # Where the section sits on the screen, not the scroll position: the status
    # line lands above the card and is 60px tall, and the browser pays for that
    # out of the scroll so that what you are reading does not move. Which is
    # the whole claim — window.scrollY moving by exactly that much is the page
    # holding still, not the page jumping.
    where = -> { page.evaluate_script(<<~JS) }
      Math.round(document.querySelector("#experiments").getBoundingClientRect().top)
    JS
    before = where.call

    fill_in "experiment[text]", with: "splitting the dinner bolus 60/40"

    watch_height(".exp-form__slot")
    click_on "Start experiment"
    assert_no_selector ".exp-form"
    sleep 0.6

    grew_through_the_middle "the card vanished in one frame"
    assert_selector ".experiment-line", text: /Experiment started\./
    # Where the section lands, once it has landed. The browser pays for the
    # status line out of the scroll, and it does that as part of settling the
    # layout — so measuring on a timer measures whatever the machine had got to
    # by then. On a runner at half this one's speed that was 59px short, which
    # is the status line almost exactly: the compensation had not happened yet,
    # not a page that jumped.
    settle_motion
    assert_in_delta before, where.call, 4
    assert_equal 2, Experiment.count
  end

  # Nothing in a panel may sit outside it. `.experiment__actions` carried
  # `margin-top: -6px`, which is invisible at rest and a bug under the fold: on
  # a run with no note those actions are the panel's only child, so they sat six
  # pixels above the panel's own top edge and `overflow:hidden` cut their top
  # third off for the length of the reveal (a reported screenshot).
  test "a panel's own rows stay inside it while it opens" do
    Experiment.create!(text: "wearing the sensor on my arm", window: "all", days: 14,
                       source: "manual", started_on: Current.today - 20, state: "running",
                       verdict: "unclear", decided_on: Current.today - 6,
                       verdict_data: { "reason" => "coverage", "covered_pct" => 41 })
    visit patterns_path

    page.execute_script(<<~JS)
      window.__above = []
      const start = performance.now()
      const tick = () => {
        const panel = document.querySelector(".experiment__open")
        if (panel) {
          const box = panel.getBoundingClientRect()
          for (const child of panel.children) {
            window.__above.push(Math.round(box.top - child.getBoundingClientRect().top))
          }
        }
        if (performance.now() - start < 900) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS

    find(".experiment__row").click
    assert_selector ".experiment__actions"
    sleep 0.6

    above = page.evaluate_script("window.__above")
    assert_operator above.length, :>, 5, "nothing was measured"
    assert_operator above.max, :<=, 0,
                    "a row was drawn #{above.max}px above the panel that clips it"
  end

  # The same chevron, on the same terms as the Therapy sheet's (§7.3).
  test "a claim's chevron turns over rather than jumping" do
    plant_overnight_lows(4)
    visit patterns_path

    watch_angle(".pattern.is-open .pattern__caret")
    find("#pattern-low_days a.pattern__row").click
    assert_selector ".pattern__sources"
    sleep 0.6
    turned_through_the_middle "the caret jumped open"

    watch_angle(".pattern.is-open .pattern__caret")
    find("#pattern-low_days a.pattern__row").click
    assert_no_selector ".pattern__sources"
    sleep 0.6
    turned_through_the_middle "the caret jumped shut"
  end

  # And the way out collapses first: the days are gone by the time the shut tab
  # comes back, so the press is where that animation has to start.
  test "closing a claim collapses its days before the shut tab lands" do
    plant_overnight_lows(4)
    visit patterns_path(open: "low_days")
    assert_selector ".pattern__sources"

    watch_height(".pattern__sources")
    find("#pattern-low_days a.pattern__row").click
    assert_no_selector ".pattern__sources"
    sleep 0.6

    grew_through_the_middle "the days vanished in one frame"
  end

  # Ignore is a form, and it used to reload the page (user report: "when pressing
  # ignore you dont jump to the top"). The row still goes at once — the tab
  # comes back with it already gone, so there is nothing left to collapse.
  test "Ignore takes the claim without taking the page to the top" do
    plant_overnight_lows(4)
    visit patterns_path(open: "low_days")
    assert_selector ".pattern__sources"
    page.execute_script("window.scrollTo(0, 300)")
    settle_motion
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 0

    click_on "Ignore"

    assert_no_selector "#pattern-low_days"
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 2
    assert_equal 1, PatternMute.count
  end

  # The three panels of "What I'm trying", which a user called a mess: a run,
  # the history behind the clock, and the create card.
  test "a run, the history and the create card all grow into place" do
    finished = Experiment.create!(text: "a finished one", window: "all", days: 14,
                                  source: "manual", started_on: Current.today - 30,
                                  state: "closed", outcome: "archived",
                                  verdict: "working", decided_on: Current.today - 16)
    Experiment.create!(text: "a running one", window: "all", days: 14, source: "manual",
                       started_on: Current.today - 3, state: "running")
    visit patterns_path

    watch_height(".experiment__open")
    find(".experiment__row").click
    assert_selector ".experiment__open"
    sleep 0.6
    grew_through_the_middle "the run opened at full height", minimum: 20

    find(".experiment.is-open .experiment__row").click
    assert_no_selector ".experiment__open"

    watch_height(".exp-history")
    find(".exp-history__toggle").click
    assert_selector ".exp-history"
    sleep 0.6
    grew_through_the_middle "the history appeared at full height"
    assert_text finished.text

    watch_height(".exp-form__slot")
    click_on "Try an experiment"
    assert_selector ".exp-form"
    sleep 0.6
    grew_through_the_middle "the create card appeared at full height"
  end

  # Shutting a run left the whole section dimmed to 55% for the round trip and
  # then lifted it, which on a phone read as the screen blinking. The panel has
  # shut at the press; the visit behind it is not a wait worth dimming for
  # (`accordion` keeps the frame `is-ahead`, as it does when a run opens).
  test "shutting a run does not dim the section while the visit behind it goes" do
    Experiment.create!(text: "a running one", window: "all", days: 14, source: "manual",
                       started_on: Current.today - 3, state: "running")
    visit patterns_path(experiment: Experiment.sole.id)
    assert_selector ".experiment.is-open .experiment__open"
    settle_motion

    page.execute_script(<<~JS)
      window.dimmed = false
      const frame = document.querySelector("[data-controller~='accordion']")
      new MutationObserver(() => {
        if (frame.getAttribute("aria-busy") === "true" && !frame.classList.contains("is-ahead")) window.dimmed = true
      }).observe(frame, { attributes: true, attributeFilter: [ "aria-busy", "class" ] })
    JS

    find(".experiment.is-open .experiment__row").click
    assert_no_selector ".experiment__open"
    assert_no_selector ".experiment.is-open"
    sleep 0.6

    assert_equal false, page.evaluate_script("window.dimmed"), "the section dimmed while it waited"
  end

  # A resize is answered a moment later, and a style read straight after it
  # reads the old layout.
  def wait_for_window_width(width)
    page.document.synchronize do
      actual = page.evaluate_script("window.innerWidth")
      raise Capybara::ExpectationNotMet, "window is #{actual}px wide, not #{width}" unless actual == width
    end
  end

  def assert_pill_position(expected, message)
    page.document.synchronize do
      actual = find(".tldr__pill").native.css_value("position")
      raise Capybara::ExpectationNotMet, "#{message}: the pill is #{actual}, not #{expected}" unless actual == expected
    end
  end
end
