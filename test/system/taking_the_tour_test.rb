require "application_system_test_case"

# Taking the onboarding tour, as far as it is built (SPEC §8.13): the intro, the
# first step on a saved copy of the Diary with its cursor, the lock while it
# plays and the unlock after, the ✕ that asks first, the way out, and the closing
# screen.
#
# The first step takes half a minute to play, which is the point of it and no
# reason for every test to sit through it: the tests that are not about the
# pauses run the page's clock faster (`quicken`).
class TakingTheTourTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC", setup_finished_at: Time.current)
    Current.user = @user
    sign_in_through_recovery(tour: :pending)
    visit diary_path
  end

  test "it opens with two lines, one at a time, while the first screen loads behind them" do
    click_on "Let’s start"

    assert_selector ".tour-screen", text: "To show you around, we’ll use an example week.", visible: true
    assert_no_selector ".tour-card", visible: true
    assert_no_selector ".tour-frame", visible: true
    assert_selector ".tour-screen", text: "Your data stays where it is.", wait: 6
    look "intro"

    assert_selector ".tour-frame", visible: true, wait: 8
    assert_no_selector ".tour-screen", visible: true
  end

  test "the first step plays on a saved Diary, locked while it plays, with its card and a label" do
    begin_the_first_step

    within(".tour-step", visible: true) do
      assert_text "1 of 7"
      assert_text "Diary"
      assert_text "Your days, at a glance."
      assert_text "Each tile is one day."
      assert_no_text "Your turn"
    end
    in_the_stage do
      assert_selector ".day-cell[data-day]:not(.day-cell--filler)", minimum: 14
      assert_selector ".day-cell[data-day='2026-08-19']"
      assert_selector ".tour-badge", text: "Example week"
    end
    assert_selector ".tour-shield", visible: true, wait: 0
    look "step-locked"

    # The page behind is out of reach, however it is asked.
    assert page.evaluate_script("document.querySelector('.shell').inert")
  end

  test "the Example week label is the period pill's height and on the avatar's line" do
    begin_the_first_step

    in_the_stage do
      box = ->(selector) { page.evaluate_script("(() => { const r = document.querySelector(#{selector.to_json}).getBoundingClientRect(); return { top: r.top, height: r.height, bottom: r.bottom, left: r.left, right: r.right } })()") }
      label = box.(".tour-badge")
      pill = box.(".period__pill")
      avatar = box.(".avatar-button")

      assert_in_delta pill["height"], label["height"], 1, "as tall as the period pill"
      assert_in_delta pill["top"] + pill["height"] / 2, label["top"] + label["height"] / 2, 1, "on the period pill's line"
      assert_in_delta avatar["top"] + avatar["height"] / 2, label["top"] + label["height"] / 2, 1, "and the avatar's"
      assert_operator label["right"], :<, avatar["left"], "beside the avatar and not over it"

      # The berry is left as it is, and takes no click.
      assert_equal "1", page.evaluate_script("getComputedStyle(document.querySelector('.app-header__mark')).opacity")
      assert_equal "none", page.evaluate_script("getComputedStyle(document.querySelector('.app-header__mark')).pointerEvents")
    end
  end

  test "a click on the locked screen nudges the card and says why" do
    begin_the_first_step
    find(".tour-shield").click

    assert_selector ".tour-step__watching", text: "Hold on, you can click around in a moment."
    assert_selector ".tour-step.is-bump-a, .tour-step.is-bump-b"
  end

  test "it hands the screen over: your turn, the next step, and the screen answers to you" do
    begin_the_first_step(quickly: true)
    assert_text "Your turn. Feel free to play around or go on.", wait: 5
    assert_no_selector ".tour-shield", visible: true
    assert_button "Finish" # the only step there is so far
    assert_no_button "Back"
    look "step-yours"

    # The real front end runs on the copy: a day lifts and says how it went.
    in_the_stage do
      find(".day-cell[data-day='2026-08-18']").hover
      assert_selector ".day-cell[data-day='2026-08-18'] .day-tip", visible: true
    end
  end

  test "what the example does not do says so, and goes nowhere" do
    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 20

    in_the_stage do
      find(".period__step[rel=prev]").click
      assert_equal "/tour/screens/diary_month", page.evaluate_script("window.location.pathname")
      assert_equal "", page.evaluate_script("window.location.search")
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."
  end

  test "a day pressed once the screen is yours says where days open, and Next beckons" do
    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 20

    in_the_stage do
      first(".day-cell[data-day='2026-08-18'] .day-cell__open", visible: :all).click
      assert_equal "/tour/screens/diary_month", page.evaluate_script("window.location.pathname")
    end

    assert_selector ".tour-step__hint", text: "Days open up in the next step."
    assert_no_selector ".tour-step__turn:not(.tour-step__hint)", visible: true
    assert_selector ".tour-step__actions .pill.is-pulse", text: "Finish"
    assert_no_selector ".tour-aside", visible: true
    look "hint"
  end

  test "the first step begins with a quick look at a day: the cursor, its label, and the day lifts" do
    begin_the_first_step
    assert_selector ".tour-cursor.is-on .tour-cap.is-on", text: "Hover over a day for a quick look at how it went.", wait: 8

    # The look is the page's own hover, which a script cannot cause; the example
    # copies those rules onto a class the cursor sets.
    in_the_stage do
      assert_selector ".day-cell[data-day='2026-08-12'] .day-tip", visible: true, wait: 8
    end
    look "cursor-quick-look"
    assert_selector ".tour-shield", visible: true, wait: 0
  end

  test "the first step plays to its end: a month chosen, a day tagged, and nothing sent" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share ]
    before = watched.map(&:count)

    begin_the_first_step(quickly: true)
    assert_text "Your turn. Feel free to play around or go on.", wait: 20

    in_the_stage do
      assert_equal "/tour/screens/diary_month", page.evaluate_script("window.location.pathname")
      assert_selector ".day-cell[data-day]:not(.day-cell--filler)", minimum: 30
      assert_selector ".day-cell[data-day='2026-08-12'] .tag-chip", text: "Sick"
      assert_no_selector ".paint-panel", visible: true
      assert_no_selector "dialog[open]"
    end
    assert_no_selector ".tour-cursor.is-on"
    assert_no_selector ".tour-shield", visible: true

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the screen is yours after the cursor: open the period, tag a day, take it off" do
    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 20

    in_the_stage do
      find(".period__label").click
      assert_selector "dialog[open]", wait: 5
      find("dialog .dialog__close").click
      assert_no_selector "dialog[open]"

      find(".pen-button").click
      assert_selector ".paint-panel", visible: true, wait: 5
      find(".paint-panel .chip", text: "Stress").click
      day = ".day-cell[data-day='2026-08-10']"
      assert_no_selector "#{day} .tag-chip", text: "Stress"
      find(day).click
      assert_selector "#{day} .tag-chip", text: "Stress"
      assert_equal "/tour/screens/diary_month", page.evaluate_script("window.location.pathname")

      find(day).click
      assert_no_selector "#{day} .tag-chip"
    end
    assert_no_selector ".tour-aside", visible: true
    assert_no_selector ".tour-step__hint", visible: true
  end

  # What it looks like, for the one writing the CSS: `LOOK=<dir>` leaves a picture
  # at each of the cursor's labels. It plays at its own pace, so it takes a while.
  test "looking at the first step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_first_step
    [ "Hover over a day", "Want to look further back", "A month, say", "Save it", "Had a rough day",
      "Pick a tag first", "then tap the day", "Tag as many days" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 20
      sleep 1.8
      look "play-#{i + 1}"
    end
  end

  test "nothing in the tour writes anything" do
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share ]
    before = watched.map(&:count)

    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 5
    in_the_stage do
      find(".day-cell[data-day='2026-08-18']").hover
      first(".day-cell__open", visible: :all).click
    end
    click_on "Finish"
    assert_selector ".tour-screen", text: "That’s it."

    assert_equal before, watched.map(&:count)
    assert_nil @user.reload.tour_finished_at, "only leaving or finishing for good says it is over"
  end

  test "the ✕ asks first, and keeping going changes nothing" do
    begin_the_first_step
    find(".tour-step__close").click

    assert_selector ".tour-step", text: "Leave the tour?"
    assert_text "6 more steps to go. You can restart the tour any time from Profile."
    assert_no_text "Your days, at a glance."
    look "asking"

    click_on "Keep going"
    assert_text "Your days, at a glance."
    assert_no_text "Leave the tour?"
    assert_nil @user.reload.tour_finished_at
  end

  test "leaving ends it for good, says where it lives, and gives the page back" do
    begin_the_first_step
    find(".tour-step__close").click
    click_on "Leave the tour"

    assert_selector ".tour-note", text: "No problem. The tour is in Profile if you ever want it."
    assert_no_selector ".tour-frame", visible: true
    assert_no_selector ".tour-step", visible: true
    assert_not @user.reload.tour_finished_at.nil?
    assert_not page.evaluate_script("document.querySelector('.shell').inert")
    assert_not page.evaluate_script("document.documentElement.classList.contains('is-touring')")

    # And it is the page they were on that they have: usable.
    click_on "Patterns"
    assert_current_path(/patterns/)
  end

  test "finishing shows the closing screen, and its button ends the tour and opens the Diary" do
    visit patterns_path # started from somewhere else, to see where the button leads
    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 5
    click_on "Finish"

    assert_selector ".tour-screen", text: "That’s it."
    assert_text "Now back to your own Diary."
    assert_text "Your own data is right where you left it."
    look "done"
    click_on "Back to my Diary"

    assert_current_path "/"
    assert_selector ".tabs [aria-current=page]", text: "Diary"
    assert_no_selector "#tour"
    assert_no_selector ".tour-screen", visible: true
    assert_not @user.reload.tour_finished_at.nil?
  end

  test "a refresh in the middle puts the popup back, and the tour was never marked" do
    begin_the_first_step
    page.refresh

    assert_selector ".tour-card", text: "Welcome to Diaberry, Mia."
    assert_no_selector ".tour-frame", visible: true
    assert_nil @user.reload.tour_finished_at
  end

  test "a window that shrinks takes the tour away quietly" do
    begin_the_first_step
    resize_to [ 800, 900 ]

    assert_no_selector ".tour-frame", visible: true
    assert_no_selector ".tour-step", visible: true
    assert_nil @user.reload.tour_finished_at

    resize_to DESKTOP
    assert_selector ".tour-card", text: "Welcome to Diaberry, Mia."
    assert_no_selector ".tour-frame", visible: true
  end

  private

  def begin_the_first_step(quickly: false)
    quicken if quickly
    click_on "Let’s start"
    assert_selector ".tour-frame", visible: true, wait: 8
    assert_selector ".tour-step", text: "Your days, at a glance."
    settle_motion
  end

  # The page's own timers run `by` times as fast, which is the cursor's pauses and
  # nothing else (the stylesheet's glides are not timers). For a test that is not
  # about how long anything takes.
  def quicken(by = 12)
    page.execute_script(<<~JS, by)
      const by = arguments[0]
      const real = window.setTimeout.bind(window)
      window.setTimeout = (run, ms, ...rest) => real(run, (ms || 0) / by, ...rest)
    JS
  end

  def in_the_stage(&block)
    within_frame(find(".tour-frame__page"), &block)
  end

  # `LOOK=1` leaves a picture of what a person would see, for the one writing
  # the CSS to look at; the suite itself never asks.
  def look(name)
    return unless ENV["LOOK"]

    dir = Pathname(ENV["LOOK"])
    dir.mkpath
    page.save_screenshot(dir.join("tour-#{name}.png").to_s)
  end
end
