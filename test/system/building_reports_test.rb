require "application_system_test_case"

class BuildingReportsTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_days(14)
    Question.create!(text: "Should we change my overnight basal?")
    already_on_a_phone
    sign_in_through_recovery
  end

  def seed_days(count)
    rows = []
    treatments = []
    (0...count).each do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      generated = Diaberry::SyntheticDay.new(date)
      generated.readings.each do |reading|
        at = midnight + reading.minute.minutes
        next if at > Time.current
        rows << { measured_at: at, value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
                  source_uid: "rp-#{date}-#{reading.minute}", day: date }
      end
      generated.basal.each do |segment|
        treatments << { occurred_at: midnight + segment.minute.minutes, day: date,
                        kind: "temp_basal", rate: segment.rate,
                        duration_min: segment.length.to_f, automatic: segment.automatic,
                        source_uid: "bp-#{date}-#{segment.minute}" }
      end
      generated.doses.select { it.kind == :bolus }.each do |dose|
        treatments << { occurred_at: midnight + dose.minute.minutes, day: date, kind: "bolus",
                        insulin: dose.units, source_uid: "dp-#{date}-#{dose.minute}" }
      end
    end
    GlucoseReading.import(rows)
    Treatment.import(treatments)
    (0...count).each { DayStat.recompute(Current.today - it, user: @user) }
  end

  # Save as PDF and Print are pills, so they hold their width and never shrink.
  # On a phone that left the title a 90px column and broke "Clinic visit
  # summary" over three lines, with the dates below it in a ribbon.
  test "the report header gives the title its own room on a phone" do
    report = Report.create!(title: "Clinic visit summary", preset: "clinic",
                            sections: Report::PRESETS["clinic"],
                            period_start: Current.today - 13, period_end: Current.today)
    resize_to PHONE
    visit report_path(report)

    box = page.evaluate_script(<<~JS)
      (() => {
        const head  = document.querySelector('.report__head').getBoundingClientRect()
        const stack = document.querySelector('.report__head .stack').getBoundingClientRect()
        const row   = document.querySelector('.report__head .row').getBoundingClientRect()
        return { head: head.width, stack: stack.width,
                 rowTop: row.top, stackBottom: stack.bottom }
      })()
    JS

    # Both of these hold at a real 390 and at the 500 Chrome gives on macOS.
    # Broken, the title takes 26% of the header on a phone and 42% at 500;
    # fixed, it takes 100% and 83%.
    assert_operator box["rowTop"], :>=, box["stackBottom"],
                    "the buttons should sit on their own line below the title"
    assert_operator box["stack"], :>=, box["head"] * 0.6,
                    "the title should have the width of the header, not a sliver of it"
  end

  test "the builder switches presets and makes a clinic report" do
    visit reports_path

    assert_selector ".preset--on .preset__title", text: "For my clinic"

    find(".preset", text: "For me").click
    assert_selector ".preset--on .preset__title", text: "For me"

    find(".preset", text: "For my clinic").click
    # Wait for the visit to land: clicking straight through would post the
    # sections the previous page was holding.
    assert_selector ".preset--on .preset__title", text: "For my clinic"

    click_on "Make report"

    assert_current_path %r{/reports/\d+}
    assert_text "Clinic visit summary"
    assert_text "My details"
    assert_text "Ambulatory glucose profile"
    assert_text "What I want to ask"
    assert_no_text "Day by day"
  end

  test "toggling a section off leaves it out of the document" do
    visit reports_path

    click_on "Select what is included"
    within(".toggle-row", text: "My details") { find(".toggle").click }

    assert_selector ".toggle-row", text: "My details"
    within(".toggle-row", text: "My details") { assert_selector ".toggle:not(.toggle--on)" }

    click_on "Make report"

    assert_no_text "My details"
    assert_text "Time in ranges"
  end

  test "the daily charts toggle is refused for a long period" do
    visit reports_path(length: 90)

    click_on "Select what is included"

    assert_selector ".toggle-row--blocked", text: "Daily charts"
    assert_text "Only for periods of 31 days or fewer."
  end

  test "the full record includes every day on its own" do
    visit reports_path

    find(".preset", text: "For me").click
    assert_selector ".preset--on .preset__title", text: "For me"

    click_on "Make report"

    assert_text "My full record"
    assert_text "Day by day"
    assert_selector ".day-page", count: 14
    assert_selector ".profile", count: 14
    assert_no_text "Date of birth"
  end

  # The M9 acceptance criterion. Printing is checked two ways: what the print
  # stylesheet actually says, and whether Chrome can render the page through it.
  #
  # The rules are read from the loaded stylesheet rather than by emulating print
  # media — media emulation belongs to the browser session, which every system
  # test shares, and a leaked "print" media hides the app's chrome everywhere.
  test "the print stylesheet takes the app chrome off the paper" do
    visit reports_path
    click_on "Make report"
    assert_text "Clinic visit summary"

    rules = print_rules

    assert_match(/\[data-print="?hide"?\][^{]*\{[^}]*display:\s*none/, rules,
                 "the toolbar and tab strip are marked as screen-only")
    assert_match(/\[data-print="?only"?\][^{]*\{[^}]*display:\s*flex/, rules,
                 "the print-only berry appears")
    assert_match(/\[data-print="?page"?\][^{]*\{[^}]*box-shadow:\s*none/, rules,
                 "the card is unboxed")
    assert_match(/\[data-print="?break"?\][^{]*\{[^}]*break-inside:\s*avoid/, rules,
                 "sections are kept whole across pages")
    assert_match(/@page/, all_css, "the page has print margins")

    # and on screen the print-only mark stays hidden
    assert_equal "none", display_of(".report__mark")
    assert_not_equal "none", display_of(".report__body")
  end

  test "Chrome renders the report through the print stylesheet" do
    visit reports_path
    click_on "Make report"
    assert_text "Clinic visit summary"

    pdf = print_to_pdf

    assert pdf.start_with?("%PDF"), "should be a PDF"
    assert_operator pdf.bytesize, :>, 20_000, "a report should produce a real document"
  end

  # Beside each other only when they happened to fit: "My full record" did and
  # "Clinic visit summary" did not, so a phone showed three rows in two shapes.
  test "on a phone every made report is its title over its dates, and as tall as the others" do
    resize_to PHONE
    visit reports_path
    click_on "For me"
    assert_selector ".preset--on .preset__title", text: "For me"
    click_on "Make report"
    assert_text "My full record"
    visit reports_path
    click_on "For my clinic"
    assert_selector ".preset--on .preset__title", text: "For my clinic"
    click_on "Make report"
    assert_text "Clinic visit summary"
    visit reports_path

    rows = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".archive-row__open")].map((row) => {
        const box = (selector) => row.querySelector(selector).getBoundingClientRect()
        return { title_bottom: box(".archive-row__date").bottom, dates_top: box(".archive-row__period").top,
                 height: row.getBoundingClientRect().height, text: row.querySelector(".archive-row__period").textContent.trim() }
      })
    JS

    assert_equal 2, rows.length
    rows.each do |row|
      assert_operator row["dates_top"], :>=, row["title_bottom"] - 1, "the dates sit beside the title: #{row}"
      assert_no_match(/Last/, row["text"])
      assert_match(/\A\d+( [A-Z][a-z]{2})? – \d+ [A-Z][a-z]{2}, made \d+ [A-Z][a-z]{2} \d{4}\z/, row["text"])
    end
    assert_in_delta rows.first["height"], rows.last["height"], 1, "rows are different heights: #{rows}"
  end

  test "a report opens from the list and can be deleted" do
    visit reports_path
    click_on "Make report"
    assert_text "Clinic visit summary"

    visit reports_path
    assert_selector ".archive-row__date", text: "Clinic visit summary"

    find(".archive-row__open").click
    assert_text "Made on"

    visit reports_path
    find(".archive-row__remove").click
    # The same slot, in the same place, as a filed visit's — see the twin of
    # this assertion in FilingVisitsTest.
    assert_selector ".archive-row.is-armed .archive-row__ask", text: "Really delete?"
    assert_no_selector ".archive-row.is-armed .archive-row__period", visible: true
    find(".archive-row.is-armed .archive-row__remove").click

    # No notice: the row going is the answer, and the builder answers inside its
    # own frame, which discards anything rendered outside it (§8.8.3's ruling).
    assert_no_selector ".archive-row"
    assert_no_text "That report is gone."
    assert_equal 0, Report.count
    # And the builder is left as it was, rather than reset by the delete.
    assert_selector ".preset--on .preset__title", text: "For my clinic"
  end

  private

  # Chrome renders the page through the print stylesheet, which is what a
  # "Save as PDF" actually produces.
  def print_to_pdf
    Base64.decode64(page.driver.browser.print_page(background: true))
  end

  # Every rule the stylesheet applies under print media, read from the loaded
  # stylesheet. Emulating print media would be more direct, but media emulation
  # belongs to the browser session that every system test shares, and a leaked
  # "print" hides the app's chrome in every test that follows.
  def print_rules = css_rules(print_only: true).join("\n")

  def all_css = css_rules(print_only: false).join("\n")

  def css_rules(print_only:)
    Array(page.evaluate_script(<<~JS))
      (() => {
        const out = [];
        const printOnly = #{print_only};
        for (const sheet of document.styleSheets) {
          let rules;
          try { rules = sheet.cssRules } catch (error) { continue }
          for (const rule of rules) {
            const isMedia = Boolean(rule.media);
            const isPrint = isMedia && String(rule.conditionText).indexOf("print") >= 0;
            if (printOnly && !isPrint) continue;
            // Only media blocks are descended into: @page reports an empty
            // cssRules of its own, and descending it would drop it.
            if (isMedia) { for (const inner of rule.cssRules) out.push(inner.cssText); }
            else { out.push(rule.cssText); }
          }
        }
        return out;
      })()
    JS
  end

  def display_of(selector)
    page.evaluate_script(
      "(() => { const node = document.querySelector(#{selector.to_json}); " \
      "return node ? getComputedStyle(node).display : null })()"
    )
  end

  # Every link in the builder was a whole-page visit to a different URL, so the
  # page went to the top for each one — and the panel shut with it whenever the
  # sections happened to land back on a preset (user report: "the screen jumps to the
  # top and closes the selector").
  test "picking sections and presets leaves the page where it is" do
    visit reports_path

    click_on "Select what is included"
    assert_selector ".disclosure__body", visible: true
    # The list grows into place, so the page is still short for a moment after
    # it appears — and a scroll measured then lands short with it.
    settle_motion

    scroll_to find(".toggle-row", match: :first)
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 60, "the list should be down the page"

    # On, then off again — the second press lands the set back on the clinic
    # preset exactly, which is the one that used to close the panel.
    2.times do
      find(".toggle-row", text: "Diary").find(".toggle").click

      assert_selector ".disclosure__body", visible: true
      assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 8
    end

    click_on "For me"

    assert_selector ".preset--on .preset__title", text: "For me"
    assert_selector ".disclosure__body", visible: true
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 8,
                    "switching preset moved the page"
  end

  # The switch used to arrive flipped: a frame render replaces its children, so
  # the transition was handed a new element already at its destination. Measured
  # frame by frame, the knob moved 4.5 of its 18 pixels and then jumped.
  # These switches do not animate, and that is a decision (SPEC §8.7). Three
  # attempts to make the knob travel across the frame render each measured clean
  # in a headless browser and doubled back on the maintainer's — "the toggles are all
  # green and then 1 sec later the toggle appears", then "it still double jumps"
  # twice over. A switch that lands where it should beats one that sometimes
  # goes A to B to A to B, so this test says it never appears anywhere except at
  # one end or the other.
  test "a switch is at one end or the other, and never between them" do
    visit reports_path

    page.execute_script(<<~JS)
      window.__seen = []
      const start = performance.now()
      const tick = () => {
        for (const knob of document.querySelectorAll(".toggle span")) {
          const track = knob.parentElement.getBoundingClientRect()
          window.__seen.push(Math.round(knob.getBoundingClientRect().left - track.left))
        }
        if (performance.now() - start < 900) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS

    click_on "Select what is included"
    assert_selector ".toggle-row", count: 6
    # Pressed straight away, which is when the worst of it showed.
    find(".toggle-row", text: "Diary").find(".toggle").click
    within(".toggle-row", text: "Diary") { assert_selector ".toggle--on" }
    sleep 1

    seen = page.evaluate_script("window.__seen")
    assert_operator seen.length, :>, 50, "nothing was measured"
    # 2 is off, 20 is on, and there is nothing in between: no travel, and
    # certainly nothing off to the left of its own track.
    assert_empty seen.uniq.sort - [ 0, 2, 20 ],
                 "a knob was drawn mid-journey: #{seen.uniq.sort.inspect}"
  end

  # Nothing about the animation delays the link, which is the property the first
  # attempt at this broke: it held the navigation back until the travel had
  # finished, and Make report pressed inside that window made the report the
  # server still believed in rather than the one on screen.
  test "a switch and Make report pressed together agree with each other" do
    visit reports_path(open: "1")

    within(".toggle-row", text: "My details") { find(".toggle").click }
    click_on "Make report"

    assert_no_text "Date of birth"
    assert_text "Time in ranges"
  end

  # The list opens the way the Therapy sheet's sections do (§8.11.2): it grows
  # from nothing, and on the way out it collapses before the swap that takes it
  # away lands.
  test "the list of sections grows into place, and collapses on the way out" do
    visit reports_path

    watch_height(".disclosure__body")
    click_on "Select what is included"
    assert_selector ".toggle-row", count: 6
    sleep 0.6
    grew_through_the_middle "the list appeared at full height"

    watch_height(".disclosure__body")
    click_on "Hide what is included"
    assert_no_selector ".toggle-row"
    sleep 0.6
    grew_through_the_middle "the list vanished in one frame"
  end

  # On a phone the answer to a press takes as long as the connection does, and
  # until it landed the whole builder sat dimmed with nothing changed: half a
  # second of looking frozen. A preset is the whole state its link leads to, so
  # the card lights at the press and the answer only confirms it. These hold the
  # answer back for two and a half seconds and look at the screen while it is
  # still on its way.
  teardown { slow_connection(latency: 0) }

  test "a preset lights at the press, and the builder is not dimmed while it waits" do
    visit reports_path
    slow_connection

    click_on "For me"
    seen = builder_now

    assert_equal [ "For me" ], seen["lit"]
    assert_equal "true", seen["busy"], "the answer had already come back, so this proved nothing"
    assert_equal "1", seen["opacity"], "the builder was dimmed for a press the screen had answered"
    assert_selector ".preset--on .preset__title", text: "For me", wait: 8
    assert_no_selector "turbo-frame[aria-busy]", wait: 8
    assert_selector ".preset--on .preset__title", text: "For me"
  end

  # Each preset is the whole state it leads to, so presses that overlap cannot
  # lose one another: the last is the one that stays. The page starts on the
  # clinic card, so ending on "For me" is not where it began.
  test "the last of several quick presses is the one that stays" do
    visit reports_path
    slow_connection

    click_on "For me"
    click_on "For my clinic"
    click_on "For me"

    assert_equal [ "For me" ], builder_now["lit"]
    assert_no_selector "turbo-frame[data-awaiting]", wait: 12
    assert_selector ".preset--on .preset__title", text: "For me"
  end

  # Make report sends what the page last had from the server. Pressed in the gap
  # after a preset, it would make the report from a moment ago while the screen
  # shows the one after, so it steps back for the wait.
  test "Make report does not answer while a preset waits for the server" do
    visit reports_path
    slow_connection

    click_on "For me"
    during = make_report_pointer_events

    assert_equal "none", during
    assert_no_selector "turbo-frame[data-awaiting]", wait: 10
    assert_equal "auto", make_report_pointer_events
  end

  test "a preset and Make report pressed together make the report on screen" do
    visit reports_path
    slow_connection(latency: 1200)

    click_on "For me"
    # Held back until the screen has caught up, so this is the "For me" report
    # rather than the clinic one the page was still holding.
    using_wait_time(10) { click_on "Make report" }

    assert_text "My full record", wait: 10
    assert_no_text "Date of birth"
  end

  test "a press whose answer never comes is put back" do
    visit reports_path
    # What the cards looked like when the request went out: after the press drew
    # its answer, before the connection failed.
    page.execute_script(<<~JS)
      window.__lit = null
      document.addEventListener("turbo:before-fetch-request", () => {
        window.__lit = [...document.querySelectorAll(".preset--on .preset__title")].map((n) => n.textContent.trim())
      }, { capture: true, once: true })
    JS
    slow_connection(offline: true)

    click_on "For me"

    assert_selector ".preset--on .preset__title", text: "For my clinic", wait: 8
    assert_equal [ "For me" ], page.evaluate_script("window.__lit"), "the press never drew its answer"
    assert_no_selector "turbo-frame[aria-busy]", wait: 8
    assert_no_selector "turbo-frame[data-awaiting]"
    assert_equal "auto", make_report_pointer_events
  end

  # Chrome's own network throttle, so a request takes as long as it would on a
  # phone without the test sleeping to pretend. Put back after every test: the
  # browser is shared.
  def slow_connection(latency: 2500, offline: false)
    page.driver.browser.execute_cdp("Network.enable")
    page.driver.browser.execute_cdp("Network.emulateNetworkConditions",
                                    offline: offline, latency: latency,
                                    downloadThroughput: -1, uploadThroughput: -1)
  end

  # How the builder looks right now: which cards are lit, whether its frame is
  # waiting on the network, and how dim it is.
  def builder_now
    page.evaluate_script(<<~JS)
      (() => {
        const frame = document.getElementById("report_builder")
        return {
          lit: [...document.querySelectorAll(".preset--on .preset__title")].map((n) => n.textContent.trim()),
          busy: frame.getAttribute("aria-busy"),
          opacity: getComputedStyle(frame).opacity
        }
      })()
    JS
  end

  def make_report_pointer_events
    page.evaluate_script(
      "getComputedStyle(document.querySelector('form input[type=submit]')).pointerEvents"
    )
  end
end
