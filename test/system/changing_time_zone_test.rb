require "application_system_test_case"

# Telling Diaberry about a trip, from Profile (SPEC §8.8): the window grows as
# it is answered, and saving files the days in the trip's zone.
class ChangingTimeZoneTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "Europe/Oslo")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
  end

  test "a trip: search, travelling, dates, a time, save, change the dates, remove it" do
    # The back-home calendar greys the days before the arrival, and opens on
    # this month: on the 1st or 2nd there is nothing before "yesterday" to grey.
    travel_to Time.utc(2026, 9, 16, 12)
    visit profile_path
    within(".time-zone") { assert_text "Your time zone" }
    click_on "Change time zone"

    within ".tz-window" do
      assert_selector ".dialog__head span", text: "Change time zone"
      find(".tz-search__input").fill_in with: "toky"
      assert_selector ".tz-place", text: "Tokyo"
      take_screenshot if ENV["SHOTS"]
      find(".tz-place", text: "Tokyo", match: :first).click

      assert_selector ".tz-city__name", text: "Tokyo"
      assert_text "+7 h from Oslo"
      find(".tz-kind", text: "I’m travelling").click
      assert_text "When did you arrive?"

      # Each choice re-renders the window's frame; wait for it before the next.
      first(".tz-q", text: "When did you arrive?").click_on "Yesterday"
      assert_selector "#tz-at"
      find(".tz-q", text: "When are you back home?").click_on "Pick a date"
      within(".tz-calendar") { assert_selector ".tz-calendar__day--off" }
      tomorrow = Current.today + 1
      within(".tz-calendar") do
        find("a.month-step[aria-label='Later month']").click if tomorrow.month != Current.today.month
        assert_text tomorrow.strftime("%B %Y")
        click_on tomorrow.day.to_s, exact: true
      end
      assert_no_selector ".tz-calendar"
      assert_selector "#tz-bt"
      find("#tz-at").select "3:00 pm"
      assert_selector "#tz-at option[selected]", text: "3:00 pm"
      assert_selector ".tz-window__summary", text: "Diaberry will show your glucose, insulin and carbs in Tokyo time"
      take_screenshot if ENV["SHOTS"]
      click_on "Save"
    end

    assert_no_selector ".tz-window"
    trip = ZonePeriod.trips.sole
    assert_equal 900, trip.start_minute
    within ".time-zone" do
      assert_text "Active"
      assert_text "Tokyo ·"
      assert_text "back in Oslo time on"
      assert_text "Home ·"
      if ENV["SHOTS"]
        execute_script("document.querySelector('.time-zone').scrollIntoView()")
        take_screenshot
      end

      click_on "Change dates"
    end
    within(".tz-window") { assert_selector ".dialog__head span", text: "Tokyo · change dates" }
    find(".tz-window .dialog__close").click
    assert_no_selector ".tz-window"

    within(".time-zone") { find(".tz-remove").click }
    within(".tz-confirm") do
      assert_text "Remove this trip? Those days go back to Oslo time."
      click_on "Remove"
    end
    within(".time-zone") { assert_no_text "Active" }
    assert_empty ZonePeriod.trips
  ensure
    travel_back
  end

  # "Start of the day" used to be midnight, which nobody lands at. It says nine in
  # the morning, and a return offers Today and Tomorrow, never a day that cannot be.
  test "a trip: the start of the day says its hour, and the return offers only days after the arrival" do
    open_the_arrival_question
    within ".tz-window" do
      first(".tz-q", text: "When did you arrive?").click_on "Today"
      assert_selector "#tz-at option[selected]", text: "Start of the day (9:00 am)"

      back = find(".tz-q", text: "When are you back home?")
      assert_equal [ "Tomorrow", "Pick a date" ], back.all(".tz-chip-button").map(&:text)

      back.click_on "Tomorrow"
      assert_selector "#tz-bt option[selected]", text: "Start of the day (9:00 am)"
      assert_selector ".tz-window__summary", text: "Diaberry will show your glucose, insulin and carbs in Tokyo time"
      click_on "Save"
    end

    assert_no_selector ".tz-window"
    trip = ZonePeriod.trips.sole
    assert_equal [ 540, 540 ], [ trip.start_minute, trip.end_minute ]
    assert_equal ActiveSupport::TimeZone["Asia/Tokyo"].parse("#{Current.today.iso8601} 09:00"), trip.starts_at
  end

  # A chip under the pointer fills like every other chip, and its text stays the
  # ink it was: the page's `a:hover` turns a link's text green, and the chip
  # showed beige with green text, unlike any button around it.
  test "a chip under the pointer keeps its text colour, and a chosen one stays green" do
    resize_to DESKTOP
    open_the_arrival_question

    chip = first(".tz-chip-button", text: "Today")
    at_rest = colours_of(chip)
    chip.hover
    sleep 0.3
    under_the_pointer = colours_of(chip)

    assert_equal at_rest["color"], under_the_pointer["color"], "the text turned a colour on hover"
    assert_not_equal at_rest["background"], under_the_pointer["background"], "a hovered chip fills, as the others do"

    chip.click
    chosen = colours_of(find(".tz-chip-button--on", text: "Today"))
    assert_equal "rgb(255, 255, 255)", chosen["color"]
    assert_not_equal at_rest["background"], chosen["background"]
    assert_not_equal under_the_pointer["background"], chosen["background"], "the chosen chip is green, not the hover fill"
  end

  # The questions and chips sat 24px from the window's border, close up against
  # it. A phone's screen keeps a little less than a desktop's.
  test "the window keeps its content off its border, on a desktop and on a phone" do
    [ [ DESKTOP, 32 ], [ PHONE, 26 ] ].each do |size, gutter|
      resize_to size
      visit profile_path
      click_on "Change time zone"
      within(".tz-window") { assert_selector ".dialog__head span", text: "Change time zone" }
      # The window pops in, a hair smaller at first: measure it standing still.
      page.document.synchronize do
        running = page.evaluate_script(
          "document.querySelector('.tz-window').getAnimations().filter((a) => a.playState === 'running').length"
        )
        raise Capybara::ExpectationNotMet, "the window is still moving" if running.positive?
      end

      edges = page.evaluate_script(<<~JS)
        (() => {
          const panel = document.querySelector(".tz-window").getBoundingClientRect()
          const question = document.querySelector(".tz-window .tz-q").getBoundingClientRect()
          const title = document.querySelector(".tz-window .dialog__head span").getBoundingClientRect()
          return { title: title.left - panel.left, question_left: question.left - panel.left,
                   question_right: panel.right - question.right }
        })()
      JS

      assert_equal gutter, edges["title"].round, "the title is #{edges["title"]}px in at #{size.first}px wide"
      assert_equal gutter, edges["question_left"].round
      assert_equal gutter, edges["question_right"].round
    end
  end

  # The confirmation under a trip, in the history, and the undo of a move: a
  # sentence and two buttons, held on one line they ran past the card on a phone
  # and made the whole page wider. On a Mac the window stops at 500px, where it
  # still ran a few pixels over; on CI it is the real 390 and ran over by a hundred.
  test "the remove confirmations stay inside the card on a phone" do
    ZonePeriod.first_home!("Europe/Oslo")
    move = ZonePeriod.create!(kind: "home", zone: "Europe/London", city: "London", starts_at: 60.days.ago)
    @user.update!(timezone: "Europe/London")
    active = ZonePeriod.create!(kind: "trip", zone: "America/New_York", city: "New York",
                                starts_at: 1.day.ago, ends_at: 1.day.from_now)
    past = ZonePeriod.create!(kind: "trip", zone: "America/Port_of_Spain", city: "Port of Spain",
                              starts_at: 40.days.ago, ends_at: 33.days.ago)

    resize_to PHONE
    [ profile_path(remove_zone: active.id),
      profile_path(zone_history: 1, remove_zone: past.id),
      profile_path(zone_history: 1, remove_zone: move.id) ].each do |path|
      visit path
      assert_selector ".tz-confirm"

      edges = page.evaluate_script(<<~JS)
        (() => {
          const card = document.querySelector(".layout > .card").getBoundingClientRect()
          const confirm = document.querySelector(".tz-confirm")
          const buttons = [ ...confirm.querySelectorAll("button, a") ].map((node) => node.getBoundingClientRect().right)
          return { over: Math.max(confirm.getBoundingClientRect().right, ...buttons) - card.right,
                   page: document.documentElement.scrollWidth - document.documentElement.clientWidth }
        })()
      JS

      assert_operator edges["over"], :<=, 0.5, "the confirmation runs #{edges["over"]}px past the card at #{path}"
      assert_equal 0, edges["page"], "the page is #{edges["page"]}px wider than the screen at #{path}"
    end
  end

  test "nothing by that name" do
    visit profile_path(tz: { mode: "new" })
    find(".tz-search__input").fill_in with: "qqqzz"
    assert_text "Nothing by that name. Try the nearest big city, or your country."
    find(".tz-search__input").fill_in with: "norw"
    assert_selector ".tz-place", text: "Norway"
    assert_selector ".tz-place__sub", text: "Oslo time"
  end

  private

  def open_the_arrival_question
    travel_to Time.utc(2026, 9, 16, 12)
    visit profile_path
    click_on "Change time zone"
    within ".tz-window" do
      find(".tz-search__input").fill_in with: "toky"
      find(".tz-place", text: "Tokyo", match: :first).click
      assert_selector ".tz-city__name", text: "Tokyo"
      find(".tz-kind", text: "I\u2019m travelling").click
      assert_text "When did you arrive?"
    end
  end

  def colours_of(node)
    page.evaluate_script(
      "(() => { const s = getComputedStyle(arguments[0]); return { color: s.color, background: s.backgroundColor } })()",
      node
    )
  end
end
