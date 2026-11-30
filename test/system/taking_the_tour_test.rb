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
    assert_button "Next: A single day"
    assert_no_button "Back" # nothing before the first step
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
    assert_selector ".tour-step__actions .pill.is-pulse", text: "Next: A single day"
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
  test "looking at the second step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_second_step(quickly: false)
    [ "Open any day", "you dipped to", "You set a temporary target", "insulin and carbs" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 20
      sleep 1.8
      look "play2-#{i + 1}"
    end
    assert_text "Your turn.", wait: 20
    look "play2-yours"
  end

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

  test "the second step opens a day from the Diary and reads it, and the screen is yours at the end" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    begin_the_second_step

    within(".tour-step", visible: true) do
      assert_text "2 of 7"
      assert_text "A single day"
      assert_text "Open a day to see what happened."
    end
    assert_text "Your turn. Feel free to play around or go on.", wait: 30
    assert_button "Back"
    assert_button "Next: Patterns"
    assert_no_selector ".tour-cursor.is-on"

    in_the_stage do
      assert_equal "/tour/screens/day", page.evaluate_script("window.location.pathname")
      assert_selector ".day__title", text: /17/
      assert_selector "svg.chart--glucose circle"
      assert_selector ".adjust-lane__pill", minimum: 1
    end
    assert_equal [ "GET" ], requests.uniq
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the second step's label says what the readout says at the lowest point" do
    begin_the_second_step(quickly: false)

    assert_selector ".tour-cap.is-on", text: "Open any day to see what happened.", wait: 12
    caption = find(".tour-cap.is-on", text: /you dipped to/, wait: 20).text
    assert_match(/\AAt \d{1,2}:\d{2}.* you dipped to \d+\.\d mmol\/L\. Hover along the line to read any value\.\z/, caption)

    # The card the pointer has opened is the one the label quotes.
    in_the_stage do
      assert_selector "[data-chart=glucose] [data-chart-tip]:not([hidden])", wait: 8
      time = find("[data-chart=glucose] [data-chart-tip-time]").text
      value = find("[data-chart=glucose] [data-chart-tip-value]").text
      assert_includes caption, "At #{time} you dipped to #{value}."
    end
    look "day-glucose"

    assert_selector ".tour-cap.is-on", text: "You set a temporary target after this low", wait: 12
    in_the_stage do
      assert_selector "[data-adjust-tip]:not([hidden]) [data-adjust-tip-name]", text: "Low treatment", wait: 8
      assert_selector "[data-adjust-tip-metrics]", text: "1h"
    end
    look "day-target"

    assert_selector ".tour-cap.is-on", text: "insulin and carbs still working after lunch", wait: 12
    in_the_stage do
      assert_selector "[data-chart=onboard] [data-chart-tip]:not([hidden])", wait: 8
      assert_selector "[data-chart=onboard] [data-chart-tip-second]", text: /\d+ g/
    end
    look "day-board"
  end

  test "on the day, the screen is yours: read the line, and the way back is the Diary" do
    begin_the_second_step
    assert_text "Your turn.", wait: 30

    in_the_stage do
      plot = find("svg.chart--glucose")
      page.driver.browser.action.move_to(plot.native, 120, 60).perform
      assert_selector "[data-chart=glucose] [data-chart-tip]:not([hidden])", wait: 5

      find(".day__back").click
      assert_selector ".calendar--desktop", wait: 8
      assert_equal "/tour/screens/diary", page.evaluate_script("window.location.pathname")
    end
    assert_no_selector ".tour-aside", visible: true

    # The seventeenth opens again, because this step lets it; it is the one day
    # the example has, so the others say they are not part of it.
    in_the_stage do
      first(".day-cell[data-day='2026-08-16'] .day-cell__open", visible: :all).click
      assert_equal "/tour/screens/diary", page.evaluate_script("window.location.pathname")
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."

    in_the_stage do
      first(".day-cell[data-day='2026-08-17'] .day-cell__open", visible: :all).click
      assert_selector ".day__title", text: /17/, wait: 8
    end
  end

  test "the third step plays on Patterns: a claim opens, a run starts, the stress days go, and nothing is sent" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, PatternMute ]
    before = watched.map(&:count)

    begin_the_third_step

    within(".tour-step", visible: true) do
      assert_text "3 of 7"
      assert_text "Patterns"
      assert_text "Spot a pattern. Try one change."
    end
    assert_text "Your turn. Feel free to play around or go on.", wait: 60
    assert_button "Back"
    assert_button "Next: Therapy"
    assert_no_selector ".tour-cursor.is-on"

    # It ends on the Patterns with the stress days left out, where the figure at
    # the top has gone up.
    in_the_stage do
      assert_equal "/tour/screens/patterns_hide_stress", page.evaluate_script("window.location.pathname")
      assert_selector ".chip--filter", text: "Stress days hidden"
      assert_selector ".tldr-part__value", text: "81%"
    end

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the third step's labels say what the screen says" do
    begin_the_third_step(quickly: false)

    assert_selector ".tour-cap.is-on", text: "Start here: how you are doing", wait: 12
    assert_selector ".tour-cap.is-on", text: "what Diaberry has noticed in your days", wait: 12
    assert_selector ".tour-cap.is-on", text: "Open any of these to see the days behind it.", wait: 12
    in_the_stage do
      assert_selector "#pattern-toughest_weekday .pattern__sources .source-row", minimum: 1, wait: 12
      assert_equal "/tour/screens/patterns_open", page.evaluate_script("window.location.pathname")
    end

    assert_selector ".tour-cap.is-on", text: "Spotted something to improve?", wait: 20
    in_the_stage { assert_selector "[data-create-card-target=card]:not([hidden])", wait: 5 }
    assert_selector ".tour-cap.is-on", text: "Say what you would like to try", wait: 12
    in_the_stage { assert_field "experiment[text]", with: "Dinner an hour earlier", wait: 12 }
    assert_selector ".tour-cap.is-on", text: "Start watching, and Diaberry tells you later", wait: 12
    in_the_stage do
      assert_selector "#experiments .experiment__text", text: "Dinner an hour earlier", wait: 5
      assert_selector "#experiments .experiment__badge", text: /experiment running/i, count: 2
      assert_selector ".experiment-line__text", text: "Experiment started"
      assert_no_selector "[data-create-card-target=card]:not([hidden])", wait: 5
    end
    look "patterns-started"

    assert_selector ".tour-cap.is-on", text: "When one finishes, you see whether it worked.", wait: 20
    in_the_stage do
      assert_selector "[data-accordion-key^=experiment-]:not([hidden]) .experiment__action", text: "Archive it", wait: 5
    end

    # The part of the day, and the two tags, are quoted off the page.
    caption = find(".tour-cap.is-on", text: /Which part of the day is hardest/, wait: 20).text
    in_the_stage do
      weakest = all(".part-tile").min_by { it.find(".part-tile__tir").text.to_i }
      assert_equal "Which part of the day is hardest for you? Here, it’s the #{weakest.find(".part-tile__label").text.downcase}.", caption
    end

    caption = find(".tour-cap.is-on", text: /On stress days you were/, wait: 20).text
    in_the_stage do
      row = find(".tag-row", text: "Stress")
      other = row.find(".tag-row__other").text[/\d+%/]
      assert_equal "On stress days you were #{row.find(".tag-row__tir").text} in range, on your other days #{other}.", caption
    end
    assert_selector ".tour-cap.is-on", text: /On exercise days you were \d+% in range\. Worth repeating\./, wait: 12

    assert_selector ".tour-cap.is-on", text: "Hide the stress days", wait: 12
    caption = find(".tour-cap.is-on", text: /Without those days you are at/, wait: 20).text
    assert_equal "Without those days you are at 81% in range, up from 74%.", caption
    look "patterns-without-stress"
  end

  test "on Patterns the screen is yours: a card that will not start empty, a run, a claim and the stress days" do
    begin_the_third_step
    assert_text "Your turn.", wait: 60

    in_the_stage do
      # Back to the Patterns as it was drawn, and the days put back.
      find("[data-tour=show-stress]", match: :first).click
      assert_selector ".tag-row", text: "Stress", wait: 8
      assert_equal "/tour/screens/patterns", page.evaluate_script("window.location.pathname")
      assert_no_selector ".chip--filter"

      # An empty card does not start a run; it waits for words.
      find("[data-tour=try]").click
      assert_selector "[data-create-card-target=card]:not([hidden])", wait: 5
      find("[data-tour=exp-save]").click
      assert_no_selector "#experiments .experiment__text", text: "__TOUR_TEXT__"
      assert_selector "#experiments .experiment", count: 2

      # Enter starts it the way the button does.
      find("[data-tour=exp-input]").set("Walking after dinner").send_keys(:enter)
      assert_selector "#experiments .experiment", count: 3, wait: 5
      assert_selector "#experiments .experiment__text", text: "Walking after dinner"
      assert_selector ".experiment-line", text: "Experiment started"

      # The new row opens by itself, onto what can be done with it.
      all("#experiments .experiment").last.find("[data-tour=exp-row]").click
      assert_selector "#experiment-new .experiment__open:not([hidden]) .experiment__action", text: "Edit it", wait: 5
    end
    assert_no_selector ".tour-aside", visible: true

    # A button the example does not do says so, and goes nowhere.
    in_the_stage do
      find("#experiment-new .experiment__action", text: "Stop watching").click
      assert_equal "/tour/screens/patterns", page.evaluate_script("window.location.pathname")
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."

    in_the_stage do
      find("#pattern-toughest_weekday .pattern__row").click
      assert_selector "#pattern-toughest_weekday .source-row", minimum: 1, wait: 8
      find("#pattern-toughest_weekday .pattern__row").click
      assert_no_selector "#pattern-toughest_weekday .source-row", wait: 8
      assert_equal "/tour/screens/patterns", page.evaluate_script("window.location.pathname")

      # The other claims are not part of the example.
      find("#pattern-dawn_climb .pattern__row").click
      assert_no_selector "#pattern-dawn_climb .source-row"
    end
  end

  test "looking at the third step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_third_step(quickly: false)
    [ "Start here", "what Diaberry has noticed", "Open any of these", "Spotted something", "Say what you would like",
      "Start watching", "When one finishes", "Which part of the day", "On stress days", "On exercise days",
      "Hide the stress days", "Without those days" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play3-#{i + 1}"
    end
    assert_text "Your turn.", wait: 30
    look "play3-yours"
  end

  test "the fourth step plays on Therapy: Devices opens, a setting is changed with a reason, and nothing is sent" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, Therapy::Sheet, Therapy::Setting, Therapy::Change ]
    before = watched.map(&:count)

    begin_the_fourth_step

    within(".tour-step", visible: true) do
      assert_text "4 of 7"
      assert_text "Therapy"
      assert_text "Keep track of what you change."
      assert_text "You can start today, no readings needed."
    end
    assert_text "Your turn. Feel free to play around or go on.", wait: 60
    assert_button "Next: Appointments"
    assert_no_selector ".tour-cursor.is-on"

    in_the_stage do
      assert_equal "/tour/screens/therapy_saved", page.evaluate_script("window.location.pathname")
      assert_selector "[data-tour=entry-first] .th-entry__name", text: "Smooth Glucose Value"
      assert_selector "[data-tour=entry-first] .th-entry__why", text: "Sensor was noisy at night"
    end

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the fourth step's labels go with what is on the screen" do
    begin_the_fourth_step(quickly: false)

    assert_selector ".tour-cap.is-on", text: "All your loop’s settings live here, in one place.", wait: 12
    in_the_stage { assert_selector ".th-section.is-open .th-section__head", text: "Devices", wait: 12 }

    assert_selector ".tour-cap.is-on", text: "Changed a setting? Open it here.", wait: 12
    in_the_stage { assert_selector ".th-sheet-open .th-open__name", text: "Smooth Glucose Value", wait: 12 }

    assert_selector ".tour-cap.is-on", text: "Copy over what you changed in your loop.", wait: 12
    in_the_stage { assert_selector ".th-sheet-open input.th-open__why:not([hidden])", wait: 12 }

    assert_selector ".tour-cap.is-on", text: "Add why you did it.", wait: 12
    in_the_stage { assert_field "reason", with: "Sensor was noisy at night", wait: 20 }
    look "therapy-typed"

    assert_selector ".tour-cap.is-on", text: "Save it. Your loop itself is never touched.", wait: 12
    assert_selector ".tour-cap.is-on", text: "Months from now, you will still know why you changed it.", wait: 20
    in_the_stage do
      assert_equal "/tour/screens/therapy_saved", page.evaluate_script("window.location.pathname")
      assert_selector ".th-entry__why", text: "Sensor was noisy at night"
    end
    look "therapy-saved"
  end

  test "on Therapy the screen is yours: open Devices and a row, change it, and the timeline says what you wrote" do
    begin_the_fourth_step
    assert_text "Your turn.", wait: 60

    # From the start again, through the stage's own doors.
    show_in_the_stage("therapy")
    in_the_stage do
      assert_no_selector ".th-section.is-open"
      find("[data-tour=section-open]").click
      assert_selector ".th-section.is-open", text: "Devices", wait: 8
      assert_equal "/tour/screens/therapy_devices", page.evaluate_script("window.location.pathname")

      find("[data-tour=row-open]").click
      assert_selector ".th-sheet-open", wait: 8
      assert_equal "/tour/screens/therapy_row", page.evaluate_script("window.location.pathname")

      # Nothing to save until something is different, and Cancel is the way back.
      assert_selector "button.th-open__plain--idle[disabled]"
      find("[data-tour=cancel]").click
      assert_selector ".th-row__tap", text: "Smooth Glucose Value", wait: 8
      assert_no_selector ".th-sheet-open"

      find("[data-tour=row-open]").click
      assert_selector ".th-sheet-open", wait: 8
      find("[data-tour=switch]").click
      assert_selector "[data-tour=record]:not([hidden])", wait: 5
      find("[data-tour=why]").set("Trying it for a week")
      find("[data-tour=record]").click

      assert_selector "[data-tour=entry-first] .th-entry__why", text: "Trying it for a week", wait: 8
      assert_equal "/tour/screens/therapy_saved", page.evaluate_script("window.location.pathname")
      assert_no_selector ".th-entry__why", text: "Sensor was noisy at night"
    end

    # A change saved with no reason says so, in the timeline's own words.
    show_in_the_stage("therapy_row")
    in_the_stage do
      find("[data-tour=switch]").click
      find("[data-tour=record]").click
      assert_selector "[data-tour=entry-first] .th-entry__ask", text: "Add a reason", wait: 8
      assert_no_selector "[data-tour=entry-first] .th-entry__why"
    end
    assert_no_selector ".tour-aside", visible: true

    # What the example does not do says so: another row is not part of it.
    show_in_the_stage("therapy_devices")
    in_the_stage { first(".th-row__tap", text: "CGM").click }
    assert_selector ".tour-aside", text: "This one isn’t part of the example."
  end

  test "looking at the fourth step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_fourth_step(quickly: false)
    [ "All your loop", "Changed a setting", "Copy over", "Add why", "Save it", "Months from now" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play4-#{i + 1}"
    end
    assert_text "Your turn.", wait: 30
    look "play4-yours"
  end

  test "the fifth step plays on the appointment desk: a question, ticked off, kept with what was said, and nothing is sent" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, Therapy::Sheet, Therapy::Setting, Therapy::Change ]
    before = watched.map(&:count)

    begin_the_fifth_step

    within(".tour-step", visible: true) do
      assert_text "5 of 7"
      assert_text "Appointments"
      assert_text "Go to your visit prepared."
    end
    assert_text "Your turn. Feel free to play around or go on.", wait: 60
    assert_button "Next: Reports"
    assert_no_selector ".tour-cursor.is-on"

    in_the_stage do
      assert_equal "/tour/screens/appointments_kept", page.evaluate_script("window.location.pathname")
      assert_selector ".last-time .meta", text: /Saved 19 Aug 2026/
      assert_selector ".archive-row", count: 3
    end

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the fifth step's labels go with what is on the screen" do
    begin_the_fifth_step(quickly: false)

    assert_selector ".tour-cap.is-on", text: "Thought of a question?", wait: 12
    in_the_stage { assert_field "question[text]", with: "Why the lows at 4 am?", wait: 20 }

    assert_selector ".tour-cap.is-on", text: "It waits here until your visit.", wait: 12
    in_the_stage do
      assert_selector "#questions .ask-row:not(.ask-row--done) .ask-row__text", text: "Why the lows at 4 am?", wait: 8
      assert_selector "#questions .meta", text: "1 still to ask"
    end

    assert_selector ".tour-cap.is-on", text: "Tick it off once you have asked it.", wait: 12
    in_the_stage do
      assert_selector "#questions .ask-row.ask-row--done", wait: 8
      assert_no_selector "#questions .meta", text: "still to ask"
    end

    assert_selector ".tour-cap.is-on", text: "Afterwards, note what your care team said.", wait: 12
    in_the_stage { assert_field "agreed_text", with: "Try dinner an hour earlier, and watch the 4 am lows.", wait: 20 }
    look "appointments-typed"

    assert_selector ".tour-cap.is-on", text: "You can also turn their advice into an experiment.", wait: 12
    assert_selector ".tour-cap.is-on", text: "Keep the visit, so everything is saved together.", wait: 12
    in_the_stage do
      assert_selector ".last-time .meta", text: /Saved 19 Aug 2026/, wait: 8
      assert_equal "/tour/screens/appointments_kept", page.evaluate_script("window.location.pathname")
    end
    assert_selector ".tour-cap.is-on", text: "Every past visit stays here, so you can look back any time.", wait: 20
    look "appointments-kept"
  end

  test "on the desk the screen is yours: a question, a tick, and a visit kept with your own words" do
    begin_the_fifth_step
    assert_text "Your turn.", wait: 60

    show_in_the_stage("appointments")
    in_the_stage do
      # Nothing to add until something is written.
      find("[data-tour=ask-add]", match: :first).click
      assert_no_selector "#questions .ask-row"

      fill_in "question[text]", with: "Is my breakfast ratio right?"
      find("[data-tour=ask-add]", match: :first).click
      assert_selector "#questions .ask-row .ask-row__text", text: "Is my breakfast ratio right?", wait: 5

      # The example's list holds the one question.
      fill_in "question[text]", with: "And my basal?"
      find("[data-tour=ask-add]", match: :first).click
      assert_no_selector "#questions .ask-row__text", text: "And my basal?"
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."

    in_the_stage do
      find("[data-tour=ask-check]").click
      assert_selector "#questions .ask-row.ask-row--done", wait: 5
      find("[data-tour=ask-check]").click
      assert_no_selector "#questions .ask-row--done", wait: 5

      # Kept with nothing said, it is not.
      find("[data-tour=keep]").click
      assert_equal "/tour/screens/appointments", page.evaluate_script("window.location.pathname")

      find("[data-tour=said-input]").set("Move the sensor.\nLook again in May.")
      find("[data-tour=keep]").click
      assert_selector ".last-time .meta", text: /Saved 19 Aug 2026/, wait: 8
      assert_equal "/tour/screens/appointments_kept", page.evaluate_script("window.location.pathname")

      find(".last-time [data-action='disclosure#toggle']").click
      assert_selector ".visit-note p", count: 2, wait: 5
      assert_selector "[data-tour=kept-said]", text: "Move the sensor."
      assert_selector ".visit-note p", text: "Look again in May."
      assert_selector ".ask-again__text", text: "Is my breakfast ratio right?"
      assert_no_selector ".visit-note p", text: "Try dinner an hour earlier"
    end
  end

  test "looking at the fifth step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_fifth_step(quickly: false)
    [ "Thought of a question", "It waits here", "Tick it off", "Afterwards, note", "You can also turn",
      "Keep the visit", "Every past visit" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play5-#{i + 1}"
    end
    assert_text "Your turn.", wait: 30
    look "play5-yours"
  end

  test "the sixth step plays on the reports builder: the Diary added, a report made, and the list after it, and nothing is sent" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, Therapy::Sheet, Therapy::Setting, Therapy::Change ]
    before = watched.map(&:count)

    begin_the_sixth_step

    within(".tour-step", visible: true) do
      assert_text "6 of 7"
      assert_text "Reports"
      assert_text "A report for your clinic, in one click."
    end
    assert_text "Your turn. Feel free to play around or go on.", wait: 60
    assert_button "Next: Sharing"
    assert_no_selector ".tour-cursor.is-on"

    in_the_stage do
      assert_equal "/tour/screens/reports_made", page.evaluate_script("window.location.pathname")
      assert_selector "#report_builder .archive-row", count: 4
    end

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the sixth step's labels go with what is on the screen" do
    begin_the_sixth_step(quickly: false)

    assert_selector ".tour-cap.is-on", text: "Make a report in one click…", wait: 12
    in_the_stage { assert_selector ".preset--on", text: "For my clinic" }

    assert_selector ".tour-cap.is-on", text: "…or choose exactly what goes in it.", wait: 12
    in_the_stage { assert_selector ".toggle-row", text: "My questions", wait: 8 }

    assert_selector ".tour-cap.is-on", text: "Switch any part on or off. Add your Diary, say.", wait: 12
    in_the_stage { assert_selector "a.toggle--on[aria-label='Leave out Diary']", wait: 8 }
    look "reports-diary"

    assert_selector ".tour-cap.is-on", text: "Then make the report.", wait: 12
    in_the_stage { assert_selector ".report__head", wait: 8 }

    assert_selector ".tour-cap.is-on", text: "Ready. Save it as a PDF, or print it for your visit.", wait: 12
    look "reports-report"

    assert_selector ".tour-cap.is-on", text: "Back to your reports.", wait: 12
    in_the_stage { assert_selector "#report_builder .archive-row", count: 4, wait: 8 }

    assert_selector ".tour-cap.is-on", text: "It is kept here with your earlier reports, so you can open it again.", wait: 20
    look "reports-made"
  end

  test "on the builder the screen is yours: the parts open and close, the Diary switches, and the report is made from it" do
    begin_the_sixth_step
    assert_text "Your turn.", wait: 60

    show_in_the_stage("reports")
    in_the_stage do
      # The clinic's own preset has a report to make, but the example has only the one
      # with the Diary in it.
      find("[data-tour=make]").click
      assert_equal "/tour/screens/reports", page.evaluate_script("window.location.pathname")
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."

    in_the_stage do
      find("[data-tour=details-open]").click
      assert_selector "a.toggle[aria-label='Include Diary']", wait: 8
      find("[data-tour=diary-on]").click
      assert_selector "a.toggle--on[aria-label='Leave out Diary']", wait: 8
      find("[data-tour=diary-off]").click
      assert_selector "a.toggle[aria-label='Include Diary']", wait: 8
      find("[data-tour=diary-on]").click
      assert_selector "a.toggle--on[aria-label='Leave out Diary']", wait: 8

      # A part that is not the Diary is not part of the example.
      find("a.toggle[aria-label='Include Daily charts']").click
      assert_selector "a.toggle--on[aria-label='Leave out Diary']"
      assert_no_selector "a.toggle--on[aria-label='Leave out Daily charts']"
    end

    in_the_stage { find("[data-tour=make]").click }
    in_the_stage do
      assert_selector ".report__head", wait: 8
      assert_equal "/tour/screens/report", page.evaluate_script("window.location.pathname")
      assert_text "Is my overnight basal right?"

      # The browser's print dialog has no place in a frame of saved screens.
      page.execute_script("window.__printed = 0; window.print = function() { window.__printed += 1 }")
      find("[data-tour=pdf]").click
      find("[data-tour=print]").click
      assert_equal 0, page.evaluate_script("window.__printed")
    end
    assert_selector ".tour-aside", text: "This one isn’t part of the example."

    in_the_stage do
      find("[data-tour=back]").click
      assert_selector "#report_builder .archive-row", count: 4, wait: 8
      assert_equal "/tour/screens/reports_made", page.evaluate_script("window.location.pathname")

      # A report in the list is a page of its own, and not part of the example.
      first("#report_builder .archive-row__open").click
      assert_equal "/tour/screens/reports_made", page.evaluate_script("window.location.pathname")
    end
  end

  test "looking at the sixth step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_sixth_step(quickly: false)
    [ "Make a report in one click", "or choose exactly", "Switch any part", "Then make the report",
      "Ready. Save it", "Back to your reports", "It is kept here" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play6-#{i + 1}"
    end
    assert_text "Your turn.", wait: 30
    look "play6-yours"
  end

  test "the seventh step plays on Profile: a person and a device are added, their links made, and nothing is sent" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, RevealLink, Therapy::Sheet, Therapy::Setting, Therapy::Change ]
    before = watched.map(&:count)

    begin_the_seventh_step

    within(".tour-step", visible: true) do
      assert_text "7 of 7"
      assert_text "Sharing"
      assert_text "Share with the people who worry."
    end
    assert_text "Your turn. Feel free to play around or go on.", wait: 90
    assert_button "Finish"
    assert_no_selector ".tour-cursor.is-on"

    in_the_stage do
      assert_equal "/tour/screens/profile", page.evaluate_script("window.location.pathname")
      assert_selector "#sharing .share-row", count: 4
      assert_selector "#sharing .share-row__name", text: "Anna"
      assert_selector "#sharing .share-row__name", text: "Bedroom tablet"
      assert_selector "#sharing .icon-tile--34[title='A tablet']"
      assert_no_selector "dialog[open]", wait: 3
      assert_selector ".sharing__add a", text: "Add a person"
    end

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
  end

  test "the seventh step's labels go with what is on the screen" do
    begin_the_seventh_step(quickly: false)

    assert_selector ".tour-cap.is-on", text: "Someone worries about you? Add them by name.", wait: 15
    assert_selector ".tour-cap.is-on", text: "Just a name, so you know whose link is whose.", wait: 15
    in_the_stage { assert_selector "#sharing .share-composer__title", text: "Add a person", wait: 8 }

    assert_selector ".tour-cap.is-on", text: "Make a private link, just for them.", wait: 20
    in_the_stage { assert_field "share[name]", with: "Anna", wait: 20 }

    assert_selector ".tour-cap.is-on", text: "Copy it and send it.", wait: 20
    in_the_stage do
      assert_selector "dialog[open] .share-panel__title", text: "Send Anna an invite", wait: 8
      assert_selector "#sharing .share-row__name", text: "Anna"
    end
    look "sharing-invite"

    assert_selector ".tour-cap.is-on", text: "Or add a device, like a kitchen display.", wait: 25
    in_the_stage { assert_no_selector "dialog[open]", wait: 5 }
    assert_selector ".tour-cap.is-on", text: "A tablet, a watch, a spare phone", wait: 15
    in_the_stage { assert_selector "#sharing .share-composer__title", text: "Add a device", wait: 8 }
    assert_selector ".tour-cap.is-on", text: "Give it a name you will recognise.", wait: 15
    assert_selector ".tour-cap.is-on", text: "Then make its link.", wait: 20
    in_the_stage { assert_field "share[name]", with: "Bedroom tablet", wait: 20 }

    assert_selector ".tour-cap.is-on", text: "Copy the address into the device…", wait: 20
    in_the_stage do
      assert_selector "dialog[open] .share-panel__title", text: "Set up Bedroom tablet", wait: 8
      assert_selector ".share-field__value", text: "diaberry.example.com/b/"
    end
    look "sharing-device"

    assert_selector ".tour-cap.is-on", text: "…or set it up from another device.", wait: 15
    assert_selector ".tour-cap.is-on", text: "Point its camera at this code.", wait: 15
    in_the_stage { assert_selector "dialog[open] svg.share-qr", wait: 8 }
    look "sharing-qr"
  end

  test "on Profile the screen is yours: people and devices are added, Copy copies nowhere, and every other control is refused" do
    begin_the_seventh_step
    assert_text "Your turn.", wait: 90

    show_in_the_stage("profile")
    in_the_stage do
      find("[data-tour=add-person]").click
      assert_selector ".share-composer__title", text: "Add a person", wait: 5
      find(".share-composer [data-tour=share-cancel]").click
      assert_no_selector ".share-composer"
      assert_selector ".sharing__add a", text: "Add a person"

      find("[data-tour=add-person]").click
      fill_in "share[name]", with: "Sofia Berg"
      find("[data-tour=make-link]").click
      assert_selector "dialog[open] .share-panel__title", text: "Send Sofia Berg an invite", wait: 5
      assert_selector "#sharing .share-row .initials", text: "SB"
      assert_selector "#sharing .share-row__name", text: "Sofia Berg"

      # Copy says it copied, to a clipboard that is not the person's.
      assert_equal "undefined", page.evaluate_script("typeof navigator.clipboard.readText")
      find("dialog [data-tour=copy]").click
      assert_selector "dialog [data-tour=copy] [data-copy-target=label]", text: "Copied", wait: 5
      find("dialog [data-tour=share-close]").click
      assert_no_selector "dialog[open]", wait: 5

      find("[data-tour=add-device]").click
      find(".icon-tile[title=Watch]").click
      fill_in "share[name]", with: "My watch"
      find("[data-tour=make-link]").click
      assert_selector "dialog[open] .share-panel__title", text: "Set up My watch", wait: 5
      assert_selector "#sharing .icon-tile--34[title='A watch']"
      find("dialog [data-tour=setup-open]").click
      assert_selector "dialog svg.share-qr", wait: 5
      find("dialog [data-tour=share-close]").click

      # A device is waiting, then a person: the newest first among what is waiting.
      names = all("#sharing .share-row__name").map(&:text)
      assert_equal [ "Mum", "Kitchen display" ], names.first(2)
      assert_equal [ "My watch", "Sofia Berg" ], names.last(2)
    end

    # A name written with nothing in it makes nothing, as the app's button does.
    in_the_stage do
      find("[data-tour=add-person]").click
      assert find("[data-tour=make-link]", visible: :all).disabled?
      find(".share-composer [data-tour=share-cancel]").click

      # Everything else on Profile changes a setting or an account, and is refused.
      find("#sharing .share-row__remove", match: :first).click
    end
    # The line says so for a moment only, so it is asked for before anything else.
    assert_selector ".tour-aside", text: "This one isn’t part of the example."
    in_the_stage { assert_no_selector ".share-row__confirm:not([hidden])" }
  end

  test "looking at the seventh step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_seventh_step(quickly: false)
    [ "Someone worries", "Just a name", "Make a private link", "Copy it and send", "Or add a device", "A tablet, a watch",
      "Give it a name", "Then make its link", "Copy the address", "or set it up", "Point its camera" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 40
      sleep 1.5
      look "play7-#{i + 1}"
    end
    assert_text "Your turn.", wait: 40
    look "play7-yours"
  end

  test "with Reduced Motion the intro shows both lines at once, the closing lines too, and the cursor jumps instead of gliding" do
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "reduce" } ])

    click_on "Let’s start"
    assert_selector ".tour-screen", text: "To show you around, we’ll use an example week.", visible: true
    assert_selector ".tour-screen", text: "Your data stays where it is.", visible: true, wait: 1
    assert_selector ".tour-frame", visible: true, wait: 8
    assert_selector ".tour-step", text: "Your days, at a glance."

    assert_equal "0s", page.evaluate_script("getComputedStyle(document.querySelector('.tour-cursor')).transitionDuration")
    # The closing screen is not on yet; its two lines, when it is, are both there.
    %w[first second].each do |which|
      assert_equal "1", page.evaluate_script("getComputedStyle(document.querySelector('[data-tour-target=done] .tour-line--#{which}')).opacity")
      assert_equal "static", page.evaluate_script("getComputedStyle(document.querySelector('[data-tour-target=done] .tour-line--#{which}')).position")
    end
    assert_equal "none", page.evaluate_script("getComputedStyle(document.querySelector('[data-tour-target=done] .tour-screen__button')).animationName")

    quicken
    assert_text "Your turn.", wait: 40
  ensure
    # The browser outlives the test, and so does what it was told to emulate: every
    # animation test after this one would find nothing moving.
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "no-preference" } ])
  end

  test "the keyboard works in the stage: Enter presses, Escape closes the period box and the share panel, and focus lands where it should" do
    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 20

    in_the_stage do
      find("[data-tour=period]").send_keys(:enter)
      assert_selector "dialog.dialog[open]", wait: 5
      find("dialog.dialog[open]").send_keys(:escape)
      assert_no_selector "dialog.dialog[open]", wait: 5
    end

    show_in_the_stage("profile")
    in_the_stage do
      find("[data-tour=add-person]").send_keys(:enter)
      assert_selector ".share-composer", wait: 5
      assert_equal "share-name", page.evaluate_script("document.activeElement.id"), "the form takes focus, so typing goes in it"

      page.send_keys("Kim")
      page.send_keys(:enter)
      assert_selector "dialog[open] .share-panel__title", text: "Send Kim an invite", wait: 5

      find("dialog[open] .share-panel").send_keys(:escape)
      assert_no_selector "dialog[open]", wait: 5
      assert_selector "#sharing .share-row__name", text: "Kim"
    end
  end

  test "nothing in the tour writes anything" do
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, Therapy::Sheet, Therapy::Setting, Therapy::Change ]
    before = watched.map(&:count)

    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 5
    in_the_stage do
      find(".day-cell[data-day='2026-08-18']").hover
      first(".day-cell__open", visible: :all).click
    end
    click_on "Next: A single day"
    assert_text "Your turn.", wait: 30
    click_on "Next: Patterns"
    assert_text "Your turn.", wait: 40
    in_the_stage do
      find("[data-tour=try]").click
      find("[data-tour=exp-input]").set("Walking after dinner")
      find("[data-tour=exp-save]").click
      assert_selector "#experiments .experiment__text", text: "Walking after dinner", wait: 5
    end
    click_on "Next: Therapy"
    assert_text "Your turn.", wait: 40
    click_on "Next: Appointments"
    assert_text "Your turn.", wait: 40
    click_on "Next: Reports"
    assert_text "Your turn.", wait: 40
    click_on "Next: Sharing"
    assert_text "Your turn.", wait: 40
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
    assert_text "Your turn.", wait: 20
    click_on "Next: A single day"
    assert_text "Your turn.", wait: 30
    click_on "Next: Patterns"
    assert_text "Your turn.", wait: 40
    click_on "Next: Therapy"
    assert_text "Your turn.", wait: 40
    click_on "Next: Appointments"
    assert_text "Your turn.", wait: 40
    click_on "Next: Reports"
    assert_text "Your turn.", wait: 40
    click_on "Next: Sharing"
    assert_text "Your turn.", wait: 40
    click_on "Finish"

    assert_selector ".tour-screen", text: "That’s it."
    # The second line fades in 2.1 s after the first.
    assert_text "Now back to your own Diary.", wait: 8
    assert_text "Your own data is right where you left it.", wait: 8
    look "done"
    click_on "Back to my Diary"

    assert_current_path "/"
    assert_selector ".tabs [aria-current=page]", text: "Diary"
    assert_no_selector "#tour"
    assert_no_selector ".tour-screen", visible: true
    assert_not @user.reload.tour_finished_at.nil?

    # The corner is the install banner's again (or the time zone card's, which
    # this browser's clock may call for first; the banner waits behind it).
    visit patterns_path
    assert_no_selector ".tour-card", visible: true
    assert_selector ".install-banner", visible: true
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

  # The second step, reached the quick way through the first. `quickly: false`
  # gives the second its own pace, so that what it says can be read as it is said.
  def begin_the_second_step(quickly: true)
    begin_the_first_step(quickly: true)
    assert_text "Your turn.", wait: 20
    slow_down unless quickly
    click_on "Next: A single day"
    assert_selector ".tour-step", text: "Open a day to see what happened."
  end

  # The third step, reached the quick way through the first two. `quickly: false`
  # gives it its own pace.
  def begin_the_third_step(quickly: true)
    begin_the_second_step(quickly: true)
    assert_text "Your turn.", wait: 30
    slow_down unless quickly
    click_on "Next: Patterns"
    assert_selector ".tour-step", text: "Spot a pattern. Try one change."
  end

  # The fourth step, reached the quick way through the first three.
  def begin_the_fourth_step(quickly: true)
    begin_the_third_step(quickly: true)
    assert_text "Your turn.", wait: 60
    slow_down unless quickly
    click_on "Next: Therapy"
    assert_selector ".tour-step", text: "Keep track of what you change."
  end

  # The fifth step, reached the quick way through the first four.
  def begin_the_fifth_step(quickly: true)
    begin_the_fourth_step(quickly: true)
    assert_text "Your turn.", wait: 60
    slow_down unless quickly
    click_on "Next: Appointments"
    assert_selector ".tour-step", text: "Go to your visit prepared."
  end

  # The sixth step, reached the quick way through the first five.
  def begin_the_sixth_step(quickly: true)
    begin_the_fifth_step(quickly: true)
    assert_text "Your turn.", wait: 60
    slow_down unless quickly
    click_on "Next: Reports"
    assert_selector ".tour-step", text: "A report for your clinic, in one click."
  end

  # The seventh step, reached the quick way through the first six.
  def begin_the_seventh_step(quickly: true)
    begin_the_sixth_step(quickly: true)
    assert_text "Your turn.", wait: 60
    slow_down unless quickly
    click_on "Next: Sharing"
    assert_selector ".tour-step", text: "Share with the people who worry."
  end

  # Puts one of the screens in the stage, by the stage's own door (the one the
  # cursor and a press on a link use), so that a test can start from it.
  def show_in_the_stage(name)
    page.execute_script(<<~JS, name)
      const element = document.querySelector("[data-controller~=tour]")
      window.Stimulus.getControllerForElementAndIdentifier(element, "tour").stage.go(arguments[0])
    JS
    in_the_stage { assert_selector "div.shell", wait: 8 }
    in_the_stage { assert_equal "/tour/screens/#{name}", page.evaluate_script("window.location.pathname") }
  end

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
      window.realSetTimeout ||= real
      window.setTimeout = (run, ms, ...rest) => real(run, (ms || 0) / by, ...rest)
    JS
  end

  # Back to the page's own pace.
  def slow_down
    page.execute_script("if (window.realSetTimeout) window.setTimeout = window.realSetTimeout")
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
