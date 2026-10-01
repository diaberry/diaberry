require "application_system_test_case"

class ReadingADayTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    @date = Current.today - 2
    seed_the_day
    already_on_a_phone
    sign_in_through_recovery
  end

  def seed_the_day
    midnight = @date.in_time_zone("UTC").beginning_of_day
    generated = Diaberry::SyntheticDay.new(@date)
    GlucoseReading.import(generated.readings.map { |reading|
      { measured_at: midnight + reading.minute.minutes,
        value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
        source_uid: "d-#{reading.minute}", day: @date }
    })
    Treatment.import(generated.doses.map { |dose|
      { occurred_at: midnight + dose.minute.minutes, day: @date, kind: dose.kind.to_s,
        insulin: dose.units, label: dose.label, source_uid: "t-#{dose.minute}-#{dose.kind}" }
    } + generated.basal.map { |segment|
      { occurred_at: midnight + segment.minute.minutes, day: @date, kind: "temp_basal",
        rate: segment.rate, duration_min: segment.length.to_f, automatic: segment.automatic,
        source_uid: "b-#{segment.minute}" }
    })
    DayStat.recompute(@date, user: @user)
  end

  test "the three charts render and a hover reads a value out" do
    visit day_path(@date)

    assert_selector ".chart--glucose"
    assert_selector ".chart--bolus"
    assert_selector ".chart--basal"
    assert_no_selector ".chart-tip", visible: true

    find(".chart--glucose").hover

    assert_selector "[data-chart='glucose'] .chart-tip", visible: true
    # visible: :all, or an invisible line would satisfy this by not being there.
    assert_no_selector "[data-chart='glucose'] .chart-crosshair[hidden]", visible: :all
    assert_selector "[data-chart='glucose'] .chart-crosshair", visible: :all
    assert_match(/\d+:\d\d (am|pm)/, find(".chart-tip__time", visible: true).text)
    assert_match(/\d/, find(".chart-tip__value", visible: true).text)
  end

  test "moving away clears the readout" do
    visit day_path(@date)
    find(".chart--glucose").hover
    assert_selector ".chart-tip", visible: true

    find(".day__title").hover

    assert_no_selector ".chart-tip", visible: true
  end

  test "under 860px the readout is a sticky bar instead" do
    resize_to PHONE
    visit day_path(@date)

    assert_text "Drag across the charts to read your day."
    assert_no_selector ".scrub-bar", visible: true

    find(".chart--glucose").hover

    assert_selector ".scrub-bar", visible: true
    assert_no_selector ".chart-tip", visible: true
    within(".scrub-bar") { assert_match(/\d+:\d\d (am|pm)/, find(".scrub-bar__time").text) }
  end

  # The browser writes these times itself, and the server writes the ones
  # beside them (SPEC §4.9). There is no JavaScript test runner, so this is the
  # only thing that notices when controllers/clock.js drifts from Clock: an
  # exact string, never a pattern that both would satisfy.
  test "the scrub bar and the card write a reading's time exactly as the server does" do
    seed_a_reading_at(7 * 60 + 5)
    at_705 = (46 + (425 / 1440.0) * 954) / 1000.0

    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    assert_equal "7:05 am", find(".chart-tip__time", visible: true).text

    resize_to PHONE
    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    within(".scrub-bar") { assert_equal "7:05 am", find(".scrub-bar__time").text }
  end

  test "on the 24-hour clock the scrub bar and the card write it padded" do
    @user.update!(clock: "24h")
    seed_a_reading_at(7 * 60 + 5)
    at_705 = (46 + (425 / 1440.0) * 954) / 1000.0

    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    assert_equal "07:05", find(".chart-tip__time", visible: true).text

    resize_to PHONE
    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    within(".scrub-bar") { assert_equal "07:05", find(".scrub-bar__time").text }
  end

  # One reading on each hour and one at `minute`, so a pointer within half an
  # hour of it can only land on it, whatever a pixel rounds to.
  def seed_a_reading_at(minute)
    day = @date - 1
    midnight = day.in_time_zone("UTC").beginning_of_day
    minutes = (0...24).map { it * 60 }.reject { (it - minute).abs < 60 } + [ minute ]
    GlucoseReading.import(minutes.map { |m|
      { measured_at: midnight + m.minutes, value_mgdl: 110, source_uid: "at-#{m}", day: day }
    })
    DayStat.recompute(day, user: @user)
  end

  # A chart that keeps its proportions is 71px tall on a phone: a day squeezed
  # into a ribbon, with no room to put a finger. It is stretched below 700px,
  # and the dots are scaled back so the trace gains the height, not the dots.
  test "on a phone the charts are tall enough to read and to drag on" do
    resize_to PHONE
    visit day_path(@date)

    shape = page.evaluate_script(<<~JS)
      (() => {
        const plot = document.querySelector('.chart--glucose').getBoundingClientRect()
        const dot = document.querySelector('.chart--glucose circle').getBoundingClientRect()
        return { ratio: plot.height / plot.width, dot: dot.width / dot.height }
      })()
    JS

    assert_operator shape["ratio"], :>=, 0.4,
                    "the phone's glucose chart should be tall, not a ribbon"
    assert_in_delta 1.0, shape["dot"], 0.15, "a stretched dot should still be round"
  end

  # On a phone the rail is under the card, not beside it, so the card stretching
  # to a screenful is white space rather than a column ending level with
  # another. A day with no readings in it is where that showed most.
  test "on a phone the card ends where its content does" do
    resize_to PHONE
    visit day_path(@date - 30)
    assert_text "No readings landed on this day."

    slack = page.evaluate_script(<<~JS)
      (() => {
        const card = document.querySelector('.layout > .card').getBoundingClientRect()
        const body = document.querySelector('.card__body').getBoundingClientRect()
        return card.bottom - body.bottom
      })()
    JS

    # The card's own padding, and nothing else.
    assert_operator slack, :<=, 60, "the card should end at its content, not at a screenful"
  end

  # Sideways the same phone is 390px tall, and the chrome above the charts came
  # to 295 of it. On a short viewport the charts lie down instead.
  test "a short viewport gets squat charts and no berry" do
    resize_to PHONE_SIDEWAYS
    visit day_path(@date)

    assert_no_selector ".app-header__mark", visible: true

    ratio = page.evaluate_script(<<~JS)
      (() => {
        const plot = document.querySelector('.chart--glucose').getBoundingClientRect()
        return plot.height / plot.width
      })()
    JS

    # 0.18 laid down against the 0.22 the viewBox draws.
    assert_operator ratio, :<=, 0.20, "a short viewport should lay the chart down"
  end

  # The line is too short for all of it on a phone, and wrapping put the pen
  # alone on a line under the date. The title, the day pager and the pen share
  # the first line, the pen keeps the top right corner, and the chips take the
  # line below, reading from the left (SPEC §8.3.7).
  test "on a phone the pager and the pen share the title's line and the chips take the line below" do
    DayTag.create!(tag: Tag.find_by!(name: "Travel"), day: @date)
    resize_to PHONE
    visit day_path(@date)

    box = page.evaluate_script(<<~JS)
      (() => {
        const rect = (selector) => document.querySelector(selector).getBoundingClientRect()
        const head = rect('.day__head'), title = rect('.day__title--short')
        const pager = rect('.day__pager'), pen = rect('.day__tag-button'), chips = rect('.day__chips')
        return { headRight: head.right, headLeft: head.left,
                 titleTop: title.top, titleBottom: title.bottom, titleRight: title.right,
                 pagerLeft: pager.left, pagerRight: pager.right, pagerTop: pager.top,
                 penLeft: pen.left, penTop: pen.top, penBottom: pen.bottom, penRight: pen.right,
                 penWidth: pen.width, chipsTop: chips.top, chipsLeft: chips.left }
      })()
    JS

    assert_in_delta box["headRight"], box["penRight"], 2, "the pen should sit at the right edge"
    assert_in_delta box["titleTop"], box["penTop"], 2, "the pen should be level with the title"
    assert_in_delta box["titleTop"], box["pagerTop"], 2, "and so should the pager"
    assert_operator box["titleRight"], :<=, box["pagerLeft"] + 1, "the pager should not sit on the title"
    assert_operator box["pagerRight"], :<=, box["penLeft"] + 1, "and the pen should not sit on the pager"
    assert_operator box["penWidth"], :>=, 44, "a finger needs 44px to hit the pen"
    assert_operator box["chipsTop"], :>=, box["titleBottom"], "the chips should sit below the title"
    assert_in_delta box["headLeft"], box["chipsLeft"], 1, "the chips should read from the left"
  end

  # The title says the day's name and the chip beside the Diary pill says its
  # date, so the word "today" under a date has nothing left to do, and neither
  # has the round back button the Diary pill replaced.
  test "on a phone today is the title and the date is in the chip" do
    seed_today
    resize_to PHONE
    visit day_path(Current.today)

    assert_selector ".day__title--short", text: "Today", visible: true
    assert_selector ".day-bar__chip", text: Current.today.strftime("%b %-d"), visible: true
    assert_no_selector ".day__title--long", visible: true
    assert_no_selector ".day__today", visible: true
    assert_no_selector ".day__back", visible: true
    # The desktop's stepper and its Today pill are the other header's.
    assert_no_selector ".app-header .period", visible: true
  end

  # Below 700px the plots are stretched 2.2x tall, and a <text> inside one is
  # squeezed to a third of its width: the now pill was a smear nobody could
  # read. The same words sit in the chart's heading as a chip instead.
  test "on a phone the now pill leaves the plot for the chart's heading" do
    seed_today
    visit day_path(Current.today)

    assert_selector "[data-chart='glucose'] .now-pill", visible: true
    assert_no_selector "[data-chart='glucose'] .now-chip", visible: true

    resize_to PHONE
    visit day_path(Current.today)

    assert_no_selector "[data-chart='glucose'] .now-pill", visible: true
    assert_selector "[data-chart='glucose'] .now-chip", visible: true, text: /\d/
    assert_selector "[data-chart='basal'] .now-chip", visible: true, text: /U\/hr/
    # The chip takes the legend's place: the heading has room for one of them.
    assert_no_selector "[data-chart='glucose'] .chart-legend", visible: true
    assert_selector "[data-chart='glucose'] .now-marker", visible: :all
  end

  test "the header walks from day to day and back to the diary" do
    visit day_path(@date)

    assert_selector ".period__label", text: /\w+, \d+ \w+/

    find("a[rel=prev]").click
    assert_current_path %r{/days/#{@date - 1}}

    find("a[rel=next]").click
    assert_current_path %r{/days/#{@date}}

    find(".day__head a.day__back").click
    assert_selector ".calendar--desktop"
  end

  test "opening a day from the diary and coming back keeps the window" do
    visit diary_path(length: 30)

    # the seeded day, not whichever cell happens to be last
    find(".calendar--desktop a[href*='#{@date}']").click
    assert_selector ".chart--glucose"

    find(".day__head a.day__back").click

    assert_selector ".period__label", text: "Last month"
  end

  # Below 700px the header is the Diary pill and the date chip (SPEC §8.3.7), and
  # the tabs go: a day is not a section, and the pill is the way up.
  test "on a phone the Diary pill goes up and keeps the window" do
    resize_to PHONE
    visit day_path(@date, length: 30)

    assert_no_selector ".tabs", visible: true
    find(".day-bar__pill", text: "Diary").click

    assert_current_path diary_path(length: 30)
    assert_selector ".period__label", text: "Last month"
  end

  test "on a phone the pager steps a day, and its later day is dead on today" do
    seed_today
    resize_to PHONE
    visit day_path(Current.today)

    assert_selector ".day__step--off[aria-disabled=true]", visible: true
    assert_no_selector ".day__pager a[aria-label='The day after']"

    find(".day__pager a[aria-label='The day before']").click
    assert_current_path day_path(Current.today - 1), ignore_query: true
    assert_selector ".day__title--short", text: "Yesterday"

    find(".day__pager a[aria-label='The day after']").click
    assert_current_path day_path(Current.today), ignore_query: true
    assert_selector ".day__title--short", text: "Today"
  end

  test "on a phone the date chip and the title open the picker, which has a Today button" do
    seed_today
    resize_to PHONE
    visit day_path(@date)

    find(".day-bar__chip").click
    assert_selector "dialog[open] .dialog__head", text: "Pick a day"
    assert_selector "dialog[open] .dialog__today", text: "Today", visible: true
    find(".dialog__close").click
    assert_no_selector "dialog[open]"

    find(".day__title--short").click
    assert_selector "dialog[open] .dialog__head", text: "Pick a day"

    find(".dialog__today").click
    assert_current_path day_path(Current.today), ignore_query: true
    assert_no_selector "dialog[open]"
  end

  test "the picker has no Today button on today, and none to see above a phone" do
    seed_today
    resize_to PHONE
    visit day_path(Current.today, pick: 1)
    assert_selector "dialog[open]"
    assert_no_selector ".dialog__today", visible: :all

    resize_to DESKTOP
    visit day_path(@date, pick: 1)
    assert_selector "dialog[open]"
    assert_no_selector ".dialog__today", visible: true
  end

  # A phone's controls are a thumb's: the pills, the pager and the pen are each
  # 44px, and the tags element the stream replaces is in the page once.
  test "on a phone the controls on the head are thumb-sized and the tags are drawn once" do
    resize_to PHONE
    visit day_path(@date)

    sizes = page.evaluate_script(<<~JS)
      (() => {
        const height = (selector) => Math.round(document.querySelector(selector).getBoundingClientRect().height)
        const width = (selector) => Math.round(document.querySelector(selector).getBoundingClientRect().width)
        return { diary: height('.day-bar__pill'), chip: height('.day-bar__chip'),
                 step: [width('.day__step'), height('.day__step')],
                 title: height('.day__title--short'), pen: [width('.day__tag-button'), height('.day__tag-button')] }
      })()
    JS

    assert_equal 44, sizes["diary"]
    assert_equal 44, sizes["chip"]
    assert_equal [ 44, 44 ], sizes["step"]
    assert_operator sizes["title"], :>=, 44
    assert_equal [ 44, 44 ], sizes["pen"]
    assert_selector ".day__tags", count: 1, visible: :all
  end

  # A tablet is wider than a phone and keeps the header, tabs and long date it
  # has, as does anything else from 700px up.
  test "a tablet keeps the desktop header, the tabs and the long date" do
    resize_to TABLET
    visit day_path(@date)

    assert_selector ".app-header .period__label", visible: true
    assert_selector ".tabs", visible: true
    assert_selector ".day__title--long", visible: true
    assert_selector ".day__back", visible: true
    assert_no_selector ".day-bar", visible: true
    assert_no_selector ".day__pager", visible: true
    assert_no_selector ".day__title--short", visible: true
  end
  # The design gives each chart its own crosshair and its own card, rather
  # than one readout for all three.
  test "each chart answers the pointer on its own" do
    visit day_path(@date)

    find(".chart--glucose").hover
    assert_selector "[data-chart='glucose'] .chart-tip", visible: true
    assert_no_selector "[data-chart='bolus'] .chart-tip", visible: true
    assert_no_selector "[data-chart='basal'] .chart-tip", visible: true

    find(".chart--basal").hover
    assert_selector "[data-chart='basal'] .chart-tip", visible: true
    assert_no_selector "[data-chart='glucose'] .chart-tip", visible: true
  end

  test "a glucose reading is coloured by the range it is in" do
    visit day_path(@date)

    find(".chart--glucose").hover

    tone = find("[data-chart='glucose'] .chart-tip__value", visible: true)["data-tone"]
    assert_includes %w[vlow low target high vhigh], tone
  end

  # Rate first, then the stretch it covers — the order the design reads it in.
  test "the basal card names the rate and the span it holds for" do
    visit day_path(@date)

    hover_at(".chart--basal", 0.5)

    tip = find("[data-chart='basal'] .chart-tip", visible: true)
    assert_match %r{\d+\.\d\d U/hr}, tip.find(".chart-tip__value").text
    assert_match(/\d+:\d\d (am|pm) to \d+:\d\d (am|pm)/, tip.find(".chart-tip__time").text)
  end

  test "the bolus card points at one dose, and stays away when there is none near" do
    visit day_path(@date)

    minutes = Charts::BolusBars.new(Treatment.on(@date).chronological.to_a).bars.map(&:minute)
    hover_at(".chart--bolus", (46 + (minutes.first / 1440.0) * 954) / 1000.0)

    assert_selector "[data-chart='bolus'] .chart-tip", visible: true
    assert_match(/\d+\.\d\d U/, find("[data-chart='bolus'] .chart-tip__value", visible: true).text)

    quiet = (0..1439).find { |minute| minutes.none? { |dose| (dose - minute).abs < 50 } }
    skip "this day has a dose everywhere" if quiet.nil?
    hover_at(".chart--bolus", (46 + (quiet / 1440.0) * 954) / 1000.0)

    assert_no_selector "[data-chart='bolus'] .chart-tip", visible: true
  end

  # Moves the pointer to a fraction of the way across a chart.
  def hover_at(selector, fraction)
    chart = find(selector)
    width = chart.native.size.width
    page.driver.browser.action
        .move_to(chart.native, (width * (fraction - 0.5)).to_i, 0).perform
  end
  # The insulin plots are short, so the same hairline the glucose chart uses is
  # almost invisible against them, and the card floated clear of its own line.
  test "the insulin charts draw a crosshair you can see, with the card on it" do
    visit day_path(@date)

    %w[bolus basal].each { |chart| assert_card_sits_on_its_line(chart) }
  end

  def assert_card_sits_on_its_line(chart)
    if chart == "bolus"
      minutes = Charts::BolusBars.new(Treatment.on(@date).chronological.to_a).bars.map(&:minute)
      hover_at(".chart--bolus", (46 + (minutes.first / 1440.0) * 954) / 1000.0)
    else
      hover_at(".chart--basal", 0.5)
    end

    measured = page.evaluate_script(<<~JS)
      (() => {
        const block = document.querySelector("[data-chart='#{chart}']")
        const line = block.querySelector('[data-chart-crosshair]')
        const svg = block.querySelector('svg.chart').getBoundingClientRect()
        const scale = svg.height / line.ownerSVGElement.viewBox.baseVal.height
        return { stroke: parseFloat(getComputedStyle(line).strokeWidth),
                 tipBottom: block.querySelector('[data-chart-tip]').getBoundingClientRect().bottom,
                 lineTop: svg.top + 8 * scale }
      })()
    JS

    assert_operator measured["stroke"], :>, 1, chart
    assert_in_delta measured["lineTop"], measured["tipBottom"], 3,
                    "the #{chart} card should sit on its line, not float above it"
  end

  # Today's plot is a whole day wide, and the right of it has not happened yet.
  # A pointer over that half has nothing to read out (SPEC §8.3).
  test "the scrub stops at the marker" do
    # Frozen at midday, so the cut sits in the middle of the plot and there is
    # a right half to point at whatever time the suite runs.
    travel_to Time.utc(2026, 8, 21, 12, 0)
    seed_today

    visit day_path(Current.today)
    # An SVG line has no box, so Capybara never calls it visible.
    assert_selector ".now-marker", visible: :all

    hover_at(".chart--glucose", 0.1)
    assert_selector "[data-chart='glucose'] .chart-tip", visible: true

    hover_at(".chart--glucose", 0.95)
    assert_no_selector "[data-chart='glucose'] .chart-tip", visible: true
  ensure
    travel_back
  end

  # ---- the adjustments lane (SPEC §8.3.5) ------------------------------

  # Four runs, arranged so the lane has to stack: an override with a temp
  # target overlapping inside it, one in from the evening before, and one with
  # no end time at the end of the day.
  def seed_adjustments
    midnight = @date.in_time_zone("UTC").beginning_of_day
    Treatment.import([
      { occurred_at: midnight - 90.minutes, day: @date - 1, kind: "override",
        label: "Sleep", duration_min: 450.0, source_uid: "adj-sleep" },
      { occurred_at: midnight + 600.minutes, day: @date, kind: "override",
        label: "🔌 Charging", duration_min: 240.0, percentage: 130.0,
        target_low: 90.0, target_high: 108.0, source_uid: "adj-charging" },
      { occurred_at: midnight + 660.minutes, day: @date, kind: "temp_target",
        label: "Walk", duration_min: 60.0, target_low: 144.0, target_high: 144.0,
        source_uid: "adj-walk" },
      { occurred_at: midnight + 1260.minutes, day: @date, kind: "override",
        label: "Cruise", indefinite: true, source_uid: "adj-cruise" }
    ])
  end

  # The band followed a temp target's ceiling for a while (SPEC §8.3.5). On the
  # graph it read as a notch cut out of the plot, so the plot went back to the
  # person's own range and the lane under it keeps the story.
  test "a day full of adjustments draws the same one band as any other" do
    seed_adjustments
    visit day_path(@date)

    assert_selector ".adjust-lane__pill", minimum: 3, visible: :all
    assert_selector "[data-chart='glucose'] rect[fill='var(--white)']", count: 1, visible: :all
    assert_no_selector "[data-chart='glucose'] line[stroke='var(--green-500)']", visible: :all
  end

  # ---- the slide in from the diary (SPEC §8.3) -------------------------

  # The animation belongs to the move from the calendar into a day, so it is
  # the calendar that grants it. Rendering the day page again — a reload above
  # all — replayed it when the class lived in the page, and the whole day slid
  # down and back for nothing.
  test "clicking a day out of the calendar slides it in, and a reload does not" do
    visit diary_path(length: 14)
    find(".day-cell[data-day='#{@date.iso8601}'] .day-cell__open").click

    assert_selector ".card__body.day"
    assert_equal "om-rise", body_animation

    page.refresh

    assert_selector ".card__body.day"
    assert_equal "none", body_animation
  end

  # Stepping day to day is not an arrival, and neither is landing on a day from
  # a link or a bookmark.
  test "nothing else slides the day view in" do
    visit day_path(@date)
    assert_selector ".card__body.day"
    assert_equal "none", body_animation

    find(".period__step[rel='prev']").click

    assert_selector ".day__title", text: (@date - 1).strftime("%A")
    assert_equal "none", body_animation
  end

  def body_animation
    page.evaluate_script(
      "getComputedStyle(document.querySelector('.card__body.day')).animationName")
  end

  test "a day with no adjustments draws the one band it always drew" do
    visit day_path(@date)

    assert_selector "[data-chart='glucose'] rect[fill='var(--white)']", count: 1, visible: :all
    assert_no_selector "[data-chart='glucose'] line[stroke='var(--green-500)']", visible: :all
  end

  # The card is the point of the lane: a pill on its own is a shape, and the
  # hover is what makes it an explanation.
  test "hovering a pill explains it, and the glucose readout gets out of the way" do
    seed_adjustments
    visit day_path(@date)

    assert_selector ".adjust-lane__pill", count: 4, visible: :all
    assert_no_selector "[data-adjust-tip]", visible: true

    # Reading the trace first, so the test proves the card takes the readout
    # away rather than finding it already absent.
    hover_at(".chart--glucose", 0.5)
    assert_selector "[data-chart='glucose'] .chart-tip:not(.chart-tip--adjust)", visible: true

    charging = all(".adjust-lane__pill", visible: :all).find { it["data-adj-name"] == "🔌 Charging" }
    charging.hover

    within("[data-adjust-tip]") do
      assert_text "ADJUSTMENT"
      assert_text "🔌 Charging"
      assert_text "10:00 am – 2:00 pm"
      assert_text "Duration"
      assert_text "4h"
      assert_text "130% of usual"
      assert_text "5.0–6.0 mmol/L"
    end
    # The pill wins: the trace's own card and crosshair are gone.
    assert_no_selector "[data-chart='glucose'] .chart-tip:not(.chart-tip--adjust)", visible: true
    assert_selector "[data-chart='glucose'] .chart-crosshair[hidden]", visible: :all
  end

  test "a run with no end time says so instead of claiming a duration" do
    seed_adjustments
    visit day_path(@date)

    cruise = all(".adjust-lane__pill", visible: :all).find { it["data-adj-name"] == "Cruise" }
    cruise.hover

    within("[data-adjust-tip]") do
      assert_text "9:00 pm onwards"
      assert_text "no end time set"
      assert_no_text "Duration"
    end
  end

  test "the card opens leftwards rather than off the right of the plot" do
    seed_adjustments
    visit day_path(@date)

    cruise = all(".adjust-lane__pill", visible: :all).find { it["data-adj-name"] == "Cruise" }
    cruise.hover
    assert_selector "[data-adjust-tip]", visible: true

    measured = page.evaluate_script(<<~JS)
      (() => {
        const tip = document.querySelector("[data-adjust-tip]").getBoundingClientRect()
        const plot = document.querySelector(".chart--glucose").getBoundingClientRect()
        return { tipRight: tip.right, plotRight: plot.right }
      })()
    JS

    assert_operator measured["tipRight"], :<=, measured["plotRight"] + 1,
                    "a card at the end of the day should not run off the plot"
  end

  # Before this rule, mousing along the pills kept scrubbing glucose behind
  # the card, which was the original complaint (Timeline.md §4).
  test "the pointer below the plot reads nothing out of it" do
    seed_adjustments
    visit day_path(@date)

    hover_at(".chart--glucose", 0.5)
    assert_selector "[data-chart='glucose'] .chart-tip:not(.chart-tip--adjust)", visible: true

    # The hour labels, which are inside the same block and below the plot.
    find(".chart-block--laned .chart-hours").hover

    assert_no_selector "[data-chart='glucose'] .chart-tip:not(.chart-tip--adjust)", visible: true
  end

  test "leaving the pill hands the scrub back" do
    seed_adjustments
    visit day_path(@date)

    all(".adjust-lane__pill", visible: :all).first.hover
    assert_selector "[data-adjust-tip]", visible: true

    hover_at(".chart--glucose", 0.5)

    assert_no_selector "[data-adjust-tip]", visible: true
    assert_selector "[data-chart='glucose'] .chart-tip:not(.chart-tip--adjust)", visible: true
  end

  # No room for a card on a phone, so the scrub bar carries the name instead —
  # and only on a day that has one, the same rule the IOB slot follows.
  test "on a phone the scrub bar names the adjustment running at that minute" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    # 11:30 am, inside Charging and inside Walk, where the later one wins.
    hover_at(".chart--glucose", (46 + (690 / 1440.0) * 954) / 1000.0)

    assert_selector ".scrub-bar", visible: true
    within(".scrub-bar__stat--adjust") { assert_text "Walk" }

    # And an hour later, when only Charging is still running.
    hover_at(".chart--glucose", (46 + (780 / 1440.0) * 954) / 1000.0)
    within(".scrub-bar__stat--adjust") { assert_text "Charging" }
  end

  test "a day with no adjustments has no lane and no slot for one" do
    resize_to PHONE
    visit day_path(@date)

    assert_no_selector ".adjust-lane", visible: :all
    assert_no_selector ".scrub-bar__stat--adjust", visible: :all

    hover_at(".chart--glucose", 0.5)
    assert_selector ".scrub-bar", visible: true
  end

  private

  # Today, up to a few minutes ago.
  def seed_today
    midnight = Current.today.in_time_zone("UTC").beginning_of_day
    cutoff = Time.current - 3.minutes
    rows = []
    at = midnight
    while at <= cutoff
      rows << { measured_at: at, value_mgdl: 126, day: Current.today, source_uid: "n-#{at.to_i}" }
      at += 5.minutes
    end
    GlucoseReading.import(rows)
    DayStat.recompute(Current.today, user: @user)
  end
end
