require "application_system_test_case"

# Taking the onboarding tour, as far as it is built (SPEC §8.13): the intro, the
# first step on a saved copy of the Diary, the lock while it plays and the unlock
# after, the ✕ that asks first, the way out, and the closing screen. What the
# cursor does inside a step is not here yet.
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
    begin_the_first_step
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
    begin_the_first_step
    assert_text "Your turn.", wait: 5

    in_the_stage do
      first(".day-cell[data-day='2026-08-18'] .day-cell__open", visible: :all).click
      assert_equal "/tour/screens/diary", page.evaluate_script("window.location.pathname")
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."

    in_the_stage do
      find(".period__label").click
      assert_equal "/tour/screens/diary", page.evaluate_script("window.location.pathname")
      assert_equal "", page.evaluate_script("window.location.search")
    end
  end

  test "nothing in the tour writes anything" do
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share ]
    before = watched.map(&:count)

    begin_the_first_step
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
    begin_the_first_step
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

  def begin_the_first_step
    click_on "Let’s start"
    assert_selector ".tour-frame", visible: true, wait: 8
    assert_selector ".tour-step", text: "Your days, at a glance."
    settle_motion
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
