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

  # A minute near noon with a sensor reading under it. The synthetic days put
  # a sensor gap somewhere that depends on the date, so a test that hovers at a
  # fixed 12:00 reads "no sensor data" on the days the gap lands there. Inside
  # an hour, so a finger a pixel off still reads the same hour.
  def a_minute_with_a_reading(near: 12 * 60)
    Diaberry::SyntheticDay.new(@date).readings.map(&:minute)
                          .select { (10..50).cover?(it % 60) }.min_by { (it - near).abs }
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

  # A tablet is wider than a phone and narrower than a desktop: it keeps the
  # sticky bar it has. Below 700px the phone has its own reading block.
  test "under 860px the readout is a sticky bar instead" do
    resize_to TABLET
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

    resize_to TABLET
    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    within(".scrub-bar") { assert_equal "7:05 am", find(".scrub-bar__time").text }

    resize_to PHONE
    visit day_path(@date - 1)
    hover_phone_at(425)
    assert_equal "7:05 am", find("[data-day-phone-target=when]").text
  end

  test "on the 24-hour clock the scrub bar and the card write it padded" do
    @user.update!(clock: "24h")
    seed_a_reading_at(7 * 60 + 5)
    at_705 = (46 + (425 / 1440.0) * 954) / 1000.0

    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    assert_equal "07:05", find(".chart-tip__time", visible: true).text

    resize_to TABLET
    visit day_path(@date - 1)
    hover_at(".chart--glucose", at_705)
    within(".scrub-bar") { assert_equal "07:05", find(".scrub-bar__time").text }

    resize_to PHONE
    visit day_path(@date - 1)
    assert_equal "Day average", find("[data-day-phone-target=when]").text
    hover_phone_at(425)
    assert_equal "07:05", find("[data-day-phone-target=when]").text
    # The axis is the clock's too.
    assert_selector ".phone-axis__label", text: "06:00"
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
  # into a ribbon, with no room to put a finger. The phone's plots are drawn at
  # a height of their own, and their dots are circles because nothing stretches
  # them (SPEC §8.3.7).
  test "on a phone the plots are tall enough to read and to drag on, and the dots are round" do
    resize_to PHONE
    visit day_path(@date)

    shape = page.evaluate_script(<<~JS)
      (() => {
        const height = (selector) => Math.round(document.querySelector(selector).getBoundingClientRect().height)
        const dot = document.querySelector('.phone-plot--glucose circle:not(.phone-ring)').getBoundingClientRect()
        return { glucose: height('.phone-plot--glucose'), basal: height('.phone-plot--basal'),
                 bolus: height('.phone-plot--bolus'), dot: dot.width / dot.height,
                 wide: getComputedStyle(document.querySelector('.day-charts--wide')).display }
      })()
    JS

    assert_equal [ 170, 48, 52 ], shape.values_at("glucose", "basal", "bolus")
    assert_in_delta 1.0, shape["dot"], 0.05, "a dot should be round"
    assert_equal "none", shape["wide"], "the desktop's charts are out of the way"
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
  # to 295 of it. On a short viewport the insulin charts lie down instead; the
  # glucose plot does not, because a squash turns its dots into ovals.
  test "a short viewport lays the insulin charts down, keeps the glucose plot true, and drops the berry" do
    resize_to PHONE_SIDEWAYS
    visit day_path(@date)

    assert_no_selector ".app-header__mark", visible: true

    shape = page.evaluate_script(<<~JS)
      (() => {
        const ratio = (selector) => {
          const box = document.querySelector(selector).getBoundingClientRect()
          return box.height / box.width
        }
        const dot = document.querySelector('.chart--glucose circle:not(.end-circle)').getBoundingClientRect()
        return { glucose: ratio('.chart--glucose'), basal: ratio('.chart--basal'), dot: dot.width / dot.height }
      })()
    JS

    assert_in_delta 0.22, shape["glucose"], 0.005, "the glucose plot keeps the proportions it is drawn in"
    assert_in_delta 1.0, shape["dot"], 0.05, "a dot should be round"
    assert_operator shape["basal"], :<=, 0.10, "a short viewport should lay the insulin charts down"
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

  # The day's header is the diary's header with other things in it, so a phone
  # moving between the two must not see it shift: the pills are as tall as the
  # diary's period pill, and the header ends on the same line (SPEC §8.3.7).
  test "on a phone the day's header is as tall as the diary's and its pills are the diary pill's height" do
    resize_to PHONE
    measure = <<~JS
      (() => {
        const box = (selector) => document.querySelector(selector).getBoundingClientRect()
        const pills = [...document.querySelectorAll('.day-bar__pill, .period__pill')]
          .filter((el) => el.offsetParent).map((el) => el.getBoundingClientRect())
        const header = box('.app-header')
        return { pills: pills.map((r) => [ r.top, r.height ]), headerTop: header.top, headerBottom: header.bottom,
                 avatarTop: box('.avatar-button').top }
      })()
    JS

    visit diary_path
    diary = page.evaluate_script(measure)
    visit day_path(@date)
    day = page.evaluate_script(measure)

    assert_equal 1, diary["pills"].length
    assert_equal 2, day["pills"].length
    day["pills"].each do |top, height|
      assert_in_delta diary["pills"].first[1], height, 0.5, "a pill on the day is not the diary pill's height"
      assert_in_delta diary["pills"].first[0], top, 0.5, "a pill on the day is not on the diary pill's line"
    end
    assert_in_delta diary["headerBottom"], day["headerBottom"], 0.5, "the day's header ends lower than the diary's"
    assert_in_delta diary["avatarTop"], day["avatarTop"], 0.5, "the avatar moved between the diary and the day"
  end

  # Below 700px today is read from the big number: the newest reading, the line
  # for now through the plots, and the ring on the trace. The pill that used to
  # be squeezed into the chart's heading is not drawn.
  test "on a phone today is the big number, the line for now and the ring" do
    seed_today
    visit day_path(Current.today)

    assert_selector "[data-chart='glucose'] .now-pill", visible: true
    assert_no_selector ".day-phone", visible: true

    resize_to PHONE
    visit day_path(Current.today)

    assert_no_selector "[data-chart='glucose'] .now-pill", visible: true
    assert_no_selector ".now-chip", visible: :all
    assert_selector ".phone-readout__value", text: /\A\d+\.\d\z/, visible: true
    assert_selector "[data-day-phone-target=when]", text: /\A(Now|\d+ min ago)\z/
    # An SVG line has no box, so Capybara never calls it visible.
    assert_selector ".phone-cursor__line:not([hidden])", visible: :all
    assert_selector ".phone-ring:not([hidden])", visible: :all
    assert_selector "[data-day-phone-target=basalRate]", text: /U\/hr/, visible: true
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

    # The window, and the day it came from as the chosen ring (SPEC §8.2 item 5)
    assert_current_path diary_path(length: 30, selected: @date.iso8601)
    assert_selector ".period__label", text: "Last month"
    assert_selector "#day-dot-#{@date.iso8601}[aria-current=true]"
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
    # The picked day's green, with white writing.
    colours = page.evaluate_script(<<~JS)
      (() => {
        const paint = (selector) => getComputedStyle(document.querySelector(selector))
        return { today: paint('.dialog__today').backgroundColor, picked: paint('.mini-calendar .is-edge').backgroundColor,
                 ink: paint('.dialog__today').color }
      })()
    JS
    assert_equal colours["picked"], colours["today"]
    assert_equal "rgb(255, 255, 255)", colours["ink"]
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

  # A phone's controls are a thumb's: the pager and the pen are each 44px, the
  # pills are the diary's height with a 44px target drawn round them, and the
  # tags element the stream replaces is in the page once.
  test "on a phone the controls on the head are thumb-sized and the tags are drawn once" do
    resize_to PHONE
    visit day_path(@date)

    sizes = page.evaluate_script(<<~JS)
      (() => {
        const height = (selector) => Math.round(document.querySelector(selector).getBoundingClientRect().height)
        const width = (selector) => Math.round(document.querySelector(selector).getBoundingClientRect().width)
        // The pills are drawn the diary pill's height; the finger's 44px is the
        // ::after round each, which a bounding box does not include.
        const target = (selector) => parseFloat(getComputedStyle(document.querySelector(selector), '::after').height)
        return { diary: target('.day-bar__pill'), chip: target('.day-bar__chip'),
                 step: [width('.day__step'), height('.day__step')],
                 title: height('.day__title--short'), pen: [width('.day__tag-button'), height('.day__tag-button')] }
      })()
    JS

    assert_operator sizes["diary"], :>=, 44
    assert_operator sizes["chip"], :>=, 44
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
  # Each chart gets its own crosshair and its own card, rather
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

  # Rate first, then the stretch it covers.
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
  # the card, which was the original complaint (SPEC §8.3.5).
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

  # No room for a card on a phone, so the line under the number carries the name
  # of whatever was running at the finger.
  test "on a phone the line under the number names the adjustment running at that minute" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    assert_selector ".phone-chip", visible: :all
    assert_no_selector ".phone-chip", visible: true

    # 11:30 am, inside Charging and inside Walk, where the later one wins.
    hover_phone_at(690)
    within(".phone-chip") { assert_text "Walk" }

    # And an hour later, when only Charging is still running.
    hover_phone_at(780)
    within(".phone-chip") { assert_text "Charging" }

    find(".day__title--short").hover
    assert_no_selector ".phone-chip", visible: true
  end

  test "a day with no adjustments has no chip to show, however it is read" do
    resize_to PHONE
    visit day_path(@date)

    assert_no_selector ".adjust-lane", visible: :all
    assert_no_selector ".phone-lane", visible: :all
    hover_phone_at(690)
    assert_selector "[data-day-phone-target=when]", text: /\d:\d\d (am|pm)/
    assert_no_selector ".phone-chip", visible: true
  end

  # ---- the summary cards on a phone (SPEC §8.3.7) ---------------------------

  test "on a phone the summary cards are one column, a thumb tall, and time in range still opens" do
    resize_to PHONE
    visit day_path(@date)

    shape = page.evaluate_script(<<~JS)
      (() => {
        const tiles = [...document.querySelectorAll('.rail-tile')].map((tile) => tile.getBoundingClientRect())
        const card = document.querySelector('.layout > .card').getBoundingClientRect()
        return { count: tiles.length, lefts: [...new Set(tiles.map((box) => Math.round(box.left)))],
                 shortest: Math.min(...tiles.map((box) => box.height)),
                 gap: tiles[0].top - card.bottom,
                 big: getComputedStyle(document.querySelector('.rail-tile__big b')).fontSize }
      })()
    JS

    assert_operator shape["count"], :>=, 5
    assert_equal 1, shape["lefts"].length, "one column"
    assert_operator shape["shortest"], :>=, 60
    assert_equal "42px", shape["big"]
    assert_operator shape["gap"], :<=, 16, "close under the charts' card"

    assert_no_selector ".tir-row", visible: true
    find(".rail-tile--tir").click
    assert_selector ".tir-row", minimum: 5, visible: true
  end

  test "the summary cards keep the size they have on a tablet" do
    resize_to TABLET
    visit day_path(@date)

    assert_equal "38px", page.evaluate_script("getComputedStyle(document.querySelector('.rail-tile__big b')).fontSize")
  end

  # ---- the lane and its popup on a phone (SPEC §8.3.5, §8.3.7) ---------------

  test "on a phone the lane is drawn under the glucose plot, with pills a thumb can hit" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    shape = page.evaluate_script(<<~JS)
      (() => {
        const rect = (el) => el.getBoundingClientRect()
        const plot = rect(document.querySelector('.phone-plot--glucose'))
        const lane = rect(document.querySelector('.phone-lane'))
        const pills = [...document.querySelectorAll('.phone-pill')]
        return { gap: lane.top - plot.bottom, laneHeight: lane.height, pills: pills.length,
                 hit: pills.map((pill) => Math.round(rect(pill).height)),
                 shape: Math.round(rect(document.querySelector('.phone-pill__shape')).height),
                 overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth }
      })()
    JS

    assert_equal 4, shape["pills"]
    assert_equal [ 30 ] * 4, shape["hit"], "the whole row is the target"
    assert_equal 14, shape["shape"]
    assert_equal 60, shape["laneHeight"], "two rows"
    assert_operator shape["gap"], :<=, 12, "it belongs to the plot above it"
    assert_operator shape["overflow"], :<=, 0
  end

  # What the popup says is what the desktop's card says, because both are read
  # off the same strings.
  test "tapping a pill opens its popup with the words the desktop card has" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)
    card = page.evaluate_script(<<~JS)
      (() => {
        const d = document.querySelector(".adjust-lane__pill[data-adj-name='Walk']").dataset
        return { family: d.adjFamily, name: d.adjName, when: d.adjWhen, rows: JSON.parse(d.adjRows) }
      })()
    JS

    assert_no_selector "dialog.dialog--detail[open]"
    find(".phone-pill[aria-label*='Walk']").click

    assert_selector "dialog.dialog--detail[open]"
    within("dialog.dialog--detail") do
      assert_selector ".detail__eyebrow", text: /\A#{Regexp.escape(card["family"])}\z/i
      assert_selector ".detail__name", text: card["name"]
      assert_selector ".detail__when", text: card["when"]
      assert_equal card["rows"], all(".detail__row").map { |row| row.all("span").map(&:text) }
    end
    assert card["rows"].any?, "a temp target says its duration and target"
  end

  test "a run with no end time says so in its popup" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    find(".phone-pill[aria-label*='Cruise']").click

    within("dialog.dialog--detail") do
      assert_selector ".detail__name", text: "Cruise"
      assert_selector ".detail__row", text: /Ends\s*no end time set/
    end
  end

  test "the popup closes by its button, by Escape and by a tap outside it" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    find(".phone-pill[aria-label*='Charging']").click
    assert_selector "dialog.dialog--detail[open]"
    find(".detail__close").click
    assert_no_selector "dialog.dialog--detail[open]"

    find(".phone-pill[aria-label*='Charging']").click
    assert_selector "dialog.dialog--detail[open]"
    page.driver.browser.action.send_keys(:escape).perform
    assert_no_selector "dialog.dialog--detail[open]"

    find(".phone-pill[aria-label*='Charging']").click
    assert_selector "dialog.dialog--detail[open]"
    # Straight up from the middle: the phone is 390 wide on Linux and 500 on a
    # Mac, and a sideways offset that fits one is off the page in the other.
    find("dialog.dialog--detail .dialog__wrap").click(x: 0, y: -300)
    assert_no_selector "dialog.dialog--detail[open]"
    # And it is a popup in the middle of the page, not a sheet at the bottom of it.
    find(".phone-pill[aria-label*='Charging']").click
    panel = page.evaluate_script("document.querySelector('.detail').getBoundingClientRect().toJSON()")
    viewport = page.evaluate_script("window.innerHeight")
    assert_operator panel["bottom"], :<, viewport - 40
  end

  # A tap is not the start of a read: a finger landing on a pill opens it and the
  # number under the cursor stays where it was. Real touches, as a phone sends.
  test "a touch on a pill opens it without starting a read" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)
    page.driver.browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true, maxTouchPoints: 1)
    centre = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector(".phone-pill[aria-label*='Walk'] .phone-pill__shape").getBoundingClientRect()
        return { x: box.left + box.width / 2, y: box.top + box.height / 2 }
      })()
    JS

    page.driver.browser.execute_cdp("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [ centre ])
    assert_no_selector ".day-phone[data-scrubbing]"
    page.driver.browser.execute_cdp("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])

    assert_selector "dialog.dialog--detail[open]"
    assert_selector ".detail__name", text: "Walk"
    assert_no_selector ".day-phone[data-scrubbing]"
  ensure
    page.driver.browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: false)
  end

  test "on today the chip naming what is running opens the same popup" do
    travel_to Time.utc(2026, 8, 21, 12, 0)
    seed_today
    Treatment.import([ { occurred_at: Time.current - 30.minutes, day: Current.today, kind: "override",
                         label: "Exercise", duration_min: 90.0, percentage: 80.0, source_uid: "run-now" } ])
    resize_to PHONE
    visit day_path(Current.today)

    find("button.phone-chip").click

    within("dialog.dialog--detail") do
      assert_selector ".detail__name", text: "Exercise"
      assert_selector ".detail__eyebrow", text: /adjustment/i
      assert_selector ".detail__row", text: /Insulin\s*80% of usual/
    end
  ensure
    travel_back
  end

  # The page refreshes itself every minute; a patch while someone is reading a
  # popup would close it under them (SPEC §8.2).
  test "the live refresh waits while a popup is open" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)
    page.execute_script(<<~JS)
      window.__refreshes = 0
      document.addEventListener("turbo:visit", () => { window.__refreshes += 1 })
      window.__tick = () => {
        const element = document.querySelector("[data-controller~=live-refresh]")
        window.Stimulus.getControllerForElementAndIdentifier(element, "live-refresh").refresh()
      }
    JS

    find(".phone-pill[aria-label*='Walk']").click
    assert_selector "dialog.dialog--detail[open]"
    page.execute_script("window.__tick()")
    assert_equal 0, page.evaluate_script("window.__refreshes"), "no refresh under an open popup"
    assert_selector "dialog.dialog--detail[open]"

    find(".detail__close").click
    page.execute_script("window.__tick()")
    assert_equal 1, page.evaluate_script("window.__refreshes")
  end

  test "the popup goes with the page it was opened on" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    find(".phone-pill[aria-label*='Walk']").click
    assert_selector "dialog.dialog--detail[open]"
    # Away without closing it, as a Turbo visit does when the page moves on.
    href = find(".day__pager a[aria-label='The day before']", visible: :all)[:href]
    page.execute_script("window.Turbo.visit(#{href.to_json})")

    assert_current_path day_path(@date - 1), ignore_query: true
    assert_no_selector "dialog.dialog--detail[open]"
    # Nothing is left in the browser's top layer holding the page inert.
    assert_not page.evaluate_script("!!document.querySelector('dialog:modal')")
    find(".day__pager a[aria-label='The day before']").click
    assert_current_path day_path(@date - 2), ignore_query: true
  end

  # ---- reading a day with a finger (SPEC §8.3.7) ----------------------------

  test "on a phone the time axis never lets two labels touch, on either clock" do
    # 19:00 is a window of 21 hours: seven labels, 42px apart on the narrowest phone.
    travel_to Time.utc(2026, 8, 21, 19, 0)
    seed_today
    resize_to PHONE

    visit day_path(Current.today)
    assert_equal "1260", find(".day-phone", visible: :all)["data-day-phone-window-value"]
    assert_axis_labels_apart
    assert_equal [ "12 am", "6 am", "12 pm", "6 pm" ], all(".phone-axis__label").map(&:text)

    @user.update!(clock: "24h")
    visit day_path(Current.today)
    assert_axis_labels_apart
    assert_equal [ "00:00", "06:00", "12:00", "18:00" ], all(".phone-axis__label").map(&:text)
  ensure
    travel_back
  end

  # The dashed line runs unbroken through the plots, the lane, the headings and
  # the gaps between them, and only a value cuts it: the glucose plot's values
  # are over the line, the basal, bolus and on-board paths and bars are under it
  # so that it is seen crossing them, and a heading row is blank but for its
  # words.
  test "on a phone the cursor's line is over the insulin plots, under the glucose values and the headings" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)
    hover_phone_at(12 * 60)

    layers = page.evaluate_script(<<~JS)
      (() => {
        const z = (el) => getComputedStyle(el).zIndex
        const style = (selector) => getComputedStyle(document.querySelector(selector))
        return { cursor: z(document.querySelector('.phone-cursor')),
                 over: [...document.querySelectorAll('.phone-svg--over')].map(z),
                 under: [...document.querySelectorAll('.phone-svg--under')].map(z),
                 lane: z(document.querySelector('.phone-lane')),
                 head: style('.phone-head').backgroundColor,
                 title: z(document.querySelector('.phone-title')),
                 titleGround: style('.phone-title').backgroundColor,
                 value: z(document.querySelector('.phone-key')),
                 stack: style('.day-phone__stack').isolation }
      })()
    JS

    assert_equal "1", layers["cursor"]
    # Three plots: this day has no loop samples, so no on-board plot. Glucose
    # first, as on the page.
    assert_equal [ "2", "auto", "auto" ], layers["over"],
                 "glucose's dots and numbers cut the line; basal's and bolus's paths and bars are crossed by it"
    assert_equal [ "auto" ] * 3, layers["under"], "the range, hairlines and guides are under it"
    assert_equal "2", layers["lane"]
    assert_equal "rgba(0, 0, 0, 0)", layers["head"], "a heading row is blank but for its words"
    assert_equal "2", layers["title"]
    assert_equal "2", layers["value"]
    assert_not_equal "rgba(0, 0, 0, 0)", layers["titleGround"], "and its words are on a ground of their own"
    assert_equal "isolate", layers["stack"]
    assert_selector ".phone-cursor__line:not([hidden])", visible: :all
  end

  test "on a phone a drag fills the number and the headings, and lifting puts them back" do
    resize_to PHONE
    visit day_path(@date)

    idle = page.evaluate_script(<<~JS)
      (() => {
        const text = (target) => document.querySelector(`[data-day-phone-target=${target}]`).textContent.trim()
        return { value: text('value'), when: text('when'), bolus: text('bolusTotal'), basal: text('basalTotal') }
      })()
    JS
    assert_equal "Day average", idle["when"]
    assert_match(/\A[\d.]+ U\z/, idle["bolus"])
    assert_match(/U delivered\z/, idle["basal"])
    assert_selector "[data-day-phone-target=basalRate][hidden]", visible: :all
    assert_selector ".phone-cursor__line[hidden]", visible: :all
    assert_selector ".phone-ring[hidden]", visible: :all

    hover_phone_at(a_minute_with_a_reading)

    assert_selector "[data-day-phone-target=when]", text: /\A\d+:\d\d (am|pm)\z/
    assert_selector "[data-day-phone-target=basalRate]", text: /\A\d\.\d\d U\/hr\z/, visible: true
    assert_selector "[data-day-phone-target=basalTotal]", text: /U so far\z/
    assert_selector "[data-day-phone-target=bolusTotal]", text: /U so far\z/
    assert_selector ".phone-cursor__line:not([hidden])", visible: :all
    assert_selector ".phone-ring:not([hidden])", visible: :all
    assert_selector ".day-phone[data-scrubbing]"

    # A glucose number in a range colour, from the reading at the finger.
    assert_selector "[data-day-phone-target=value][data-tone]", text: /\A\d+\.\d\z/
    assert_not_equal "gap", find("[data-day-phone-target=value]")["data-tone"]

    find(".day__title--short").hover

    assert_no_selector ".day-phone[data-scrubbing]"
    assert_equal idle["when"], find("[data-day-phone-target=when]").text
    assert_equal idle["value"], find("[data-day-phone-target=value]").text
    assert_equal idle["bolus"], find("[data-day-phone-target=bolusTotal]").text
    assert_equal idle["basal"], find("[data-day-phone-target=basalTotal]").text
    assert_selector "[data-day-phone-target=basalRate][hidden]", visible: :all
    assert_selector ".phone-cursor__line[hidden]", visible: :all
    assert_selector ".phone-ring[hidden]", visible: :all
  end

  # The dose under the finger is named in the Bolus heading, as the basal rate is
  # in Basal's, and the plot carries no number of its own.
  test "on a phone the dose under the finger is named in the bolus heading, not on the plot" do
    resize_to PHONE
    # The seeded day has a small automatic dose every hour or so, which leaves no
    # spot a finger could be far from a dose; the meals are what is left.
    Treatment.on(@date).where(kind: "smb").delete_all
    visit day_path(@date)
    minutes = Charts::BolusBars.new(Treatment.on(@date).chronological.to_a).bars.map(&:minute)

    assert_selector "[data-day-phone-target=bolusDose][hidden]", visible: :all
    # Bolus's key is Basal's shape, in the bolus blue: a diamond was a third
    # shape beside a block and a dot.
    keys = page.evaluate_script(<<~JS)
      (() => {
        const key = (kind) => {
          const dot = document.querySelector(`.phone-dot--${kind}`).getBoundingClientRect()
          return [ dot.width, dot.height, getComputedStyle(document.querySelector(`.phone-dot--${kind}`)).transform ]
        }
        return { basal: key('basal'), bolus: key('bolus') }
      })()
    JS
    assert_equal keys["basal"], keys["bolus"]
    assert_equal "none", keys["bolus"].last

    hover_phone_at(minutes.first)

    assert_selector "[data-day-phone-target=bolusDose]", text: /\A\d+\.\d U\z/, visible: true
    assert_selector "[data-day-phone-target=bolusTotal]", text: /U so far\z/
    assert_selector ".phone-dose.is-near", count: 1, visible: :all
    assert_no_selector ".phone-plot--bolus text", visible: :all

    # A finger names a dose within 14px: about 70 minutes either side on a plot
    # 300px wide, so a minute 150 from every dose is out of reach.
    quiet = (0..1439).find { |minute| minutes.none? { |dose| (dose - minute).abs < 150 } }
    assert quiet, "the meals leave no quiet spot: #{minutes}"
    hover_phone_at(quiet)

    assert_selector "[data-day-phone-target=bolusDose][hidden]", visible: :all
    assert_no_selector ".phone-dose.is-near", visible: :all

    hover_phone_at(minutes.first)
    assert_selector "[data-day-phone-target=bolusDose]", visible: true
    find(".day__title--short").hover

    assert_selector "[data-day-phone-target=bolusDose][hidden]", visible: :all
  end

  # A mouse reads by hovering; a finger presses, drags and lifts. Chrome can send
  # real touches, which arrive as pointer events of type touch: the path a phone
  # takes, with the browser keeping vertical drags for itself.
  test "on a phone a touch reads the day while it is down and puts it back when it lifts" do
    resize_to PHONE
    visit day_path(@date)
    cdp = ->(type, **args) { page.driver.browser.execute_cdp("Input.dispatchTouchEvent", type: type, **args) }
    page.driver.browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true, maxTouchPoints: 1)

    box = page.evaluate_script(<<~JS)
      (() => {
        const rect = document.querySelector('.phone-plot--glucose').getBoundingClientRect()
        return { left: rect.left, top: rect.top, width: rect.width, height: rect.height }
      })()
    JS
    y = box["top"] + box["height"] / 2
    at = ->(share) { { x: box["left"] + box["width"] * share, y: y } }
    minute = a_minute_with_a_reading
    hour = Clock.time(minute).sub(/:\d\d/, ":\\d\\d")

    cdp.call("touchStart", touchPoints: [ at.call(minute / 1440.0 - 0.1) ])
    assert_selector ".day-phone[data-scrubbing]"
    cdp.call("touchMove", touchPoints: [ at.call(minute / 1440.0) ])
    assert_selector "[data-day-phone-target=when]", text: /\A#{hour}\z/
    cdp.call("touchEnd", touchPoints: [])

    assert_no_selector ".day-phone[data-scrubbing]"
    assert_selector "[data-day-phone-target=when]", text: "Day average"
  ensure
    page.driver.browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: false)
  end

  test "on a phone the loop's own numbers follow the finger, with a minus where it was holding back" do
    midnight = @date.in_time_zone("UTC").beginning_of_day
    OnBoardSample.import((0...288).map { |i|
      { sampled_at: midnight + (i * 5).minutes, day: @date, iob: i < 100 ? -0.5 : 2.5, cob: 14.0,
        device: "Trio", source_uid: "ds#{i}" }
    })
    @user.update!(count_carbs: true)
    resize_to PHONE
    visit day_path(@date)

    assert_selector "[data-day-phone-target=iob]", text: "IOB"
    assert_selector "[data-day-phone-target=cob]", text: "COB"

    hover_phone_at(120)
    assert_selector "[data-day-phone-target=iob]", text: "−0.50 U"
    assert_selector "[data-day-phone-target=cob]", text: "14 g"

    hover_phone_at(900)
    assert_selector "[data-day-phone-target=iob]", text: "2.50 U"

    find(".day__title--short").hover
    assert_selector "[data-day-phone-target=iob]", text: "IOB"
  end

  test "on a phone a stretch with no sensor data says so instead of the nearest reading" do
    day = @date - 1
    midnight = day.in_time_zone("UTC").beginning_of_day
    minutes = (0..60).step(5).to_a + (300..600).step(5).to_a
    GlucoseReading.import(minutes.map { |m|
      { measured_at: midnight + m.minutes, value_mgdl: 126, source_uid: "gap-#{m}", day: day }
    })
    DayStat.recompute(day, user: @user)
    resize_to PHONE
    visit day_path(day)

    # Five past three: a pixel on a 24-hour axis is about four minutes, so
    # three o'clock exactly lands on either side of it depending on the plot's width.
    hover_phone_at(185)

    assert_selector "[data-day-phone-target=value]", text: "—"
    assert_equal "gap", find("[data-day-phone-target=value]")["data-tone"]
    assert_selector "[data-day-phone-target=when]", text: /\A3:0\d am · no sensor data\z/
    assert_selector ".phone-ring[hidden]", visible: :all

    # And within fifteen minutes of a reading, that reading answers.
    hover_phone_at(70)
    assert_selector "[data-day-phone-target=value]", text: "7.0"
    assert_selector "[data-day-phone-target=when]", text: "1:00 am"
  end

  test "on a phone the finger reads nothing past the line for now" do
    travel_to Time.utc(2026, 8, 21, 12, 0)
    seed_today
    resize_to PHONE
    visit day_path(Current.today)

    # Midday: a window to 3 pm, the line at 80% of it.
    assert_equal "900", find(".day-phone", visible: :all)["data-day-phone-window-value"]
    hover_phone_at(450)
    assert_selector "[data-day-phone-target=when]", text: "7:30 am"

    hover_phone_at(850)
    assert_selector "[data-day-phone-target=when]", text: "Now"
    assert_no_selector ".day-phone[data-scrubbing]"
    assert_selector ".phone-cursor__line:not([hidden])", visible: :all
  ensure
    travel_back
  end

  # A finger down is a morph waiting to happen: the page refreshes itself every
  # minute, and a patch in the middle of a read would put the number back
  # (SPEC §8.2, §8.3).
  test "the live refresh waits while a finger is down on the charts" do
    resize_to PHONE
    visit day_path(@date)
    page.execute_script(<<~JS)
      window.__refreshes = 0
      document.addEventListener("turbo:visit", () => { window.__refreshes += 1 })
      window.__tick = () => {
        const element = document.querySelector("[data-controller~=live-refresh]")
        window.Stimulus.getControllerForElementAndIdentifier(element, "live-refresh").refresh()
      }
    JS

    plot = find(".phone-plot--glucose")
    page.driver.browser.action.move_to(plot.native, 0, 0).click_and_hold.perform
    page.execute_script("window.__tick()")
    assert_equal 0, page.evaluate_script("window.__refreshes"), "no refresh with a finger down"

    page.driver.browser.action.release.perform
    page.execute_script("window.__tick()")
    assert_equal 1, page.evaluate_script("window.__refreshes")
  end

  # The numbers used to be inside the glucose plot, at its right edge, where the
  # cursor's line and the trace itself ran through them (late on today the line
  # for now is a few pixels from that edge, and on any day a finger near the end
  # of it is). Then they were beside it, which narrowed every plot and left the
  # right edges ragged. The range is now said in the heading, like the other
  # plots' values, and the plot carries none.
  test "on a phone the glucose heading says the range at the right, and the plot has no numbers" do
    resize_to PHONE
    visit day_path(@date)

    seen = phone_chart_geometry

    assert_equal "Target 3.9 to 10.0", seen["range_note"]
    assert_equal 0, seen["glucose_text"], "the glucose plot carries no numbers"
    seen["headings"].each do |heading|
      assert_in_delta seen["glucose_box"]["right"], heading["right"], 1,
                      "a heading's values do not end at the right edge of the boxes"
    end
  end

  test "on a phone the plots, the cursor, the lane and the time axis share one right edge" do
    seed_adjustments
    resize_to PHONE
    visit day_path(@date)

    seen = phone_chart_geometry
    edge = seen["content"]["right"]

    seen["plots"].each do |plot|
      assert_in_delta edge, plot["box"]["right"], 1, "a box stops short of the card's content"
      assert_in_delta edge, plot["drawing"]["right"], 1, "a drawing stops short of its box"
    end
    assert_in_delta edge, seen["cursor"], 1, "the cursor is not as wide as the plots"
    assert_in_delta edge, seen["axis"], 1, "the time axis is not as wide as the plots"
    assert_in_delta edge, seen["lane"], 1, "the adjustments lane is not as wide as the plots"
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

  # Where the plots' boxes and drawings, the cursor, the lane, the time axis and
  # the headings' values are, in page pixels. An SVG line has no box Capybara can
  # use, so this reads them off the page.
  def phone_chart_geometry
    page.evaluate_script(<<~JS)
      (() => {
        const right = (node) => node.getBoundingClientRect().right
        const box = (node) => ({ right: right(node) })
        const glucose = document.querySelector(".phone-plot--glucose")
        const lane = document.querySelector(".phone-lane")
        return {
          content: box(document.querySelector(".day-phone")),
          glucose_box: box(glucose),
          // The carets that mark a reading past the scale are glyphs, not numbers.
          glucose_text: glucose.querySelectorAll("text:not(.phone-caret)").length,
          // The last note: on a day a reading went past the top of the scale, "^ 18+" is
          // said first and the target after it (SPEC §8.3.7).
          range_note: [...glucose.closest(".phone-block").querySelectorAll(".phone-head .phone-note")].at(-1).textContent.trim(),
          headings: [...document.querySelectorAll(".phone-block .phone-head .phone-values")].map(box),
          plots: [...document.querySelectorAll(".phone-plot")].map((plot) => (
            { box: box(plot), drawing: box(plot.querySelector(".phone-svg")) })),
          cursor: right(document.querySelector(".phone-cursor")),
          axis: right(document.querySelector(".phone-axis")),
          lane: lane ? right(lane) : null
        }
      })()
    JS
  end
end
