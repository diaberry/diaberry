require "application_system_test_case"

# Taking the onboarding tour (SPEC §8.13): the intro, each step on a saved copy of
# a screen with its cursor, the lock that stays on while it plays and after, the
# ✕ that asks first, the way out, and the closing screen. The tour is for
# watching: what the cursor does is tested here, and nothing a person could do to
# the saved screen, because nothing reaches it.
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

    assert_selector ".tour-screen", text: "To show you around, we’ll use example data.", visible: true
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
      assert_no_text "That’s how it works."
    end
    in_the_stage do
      assert_selector ".day-cell[data-day]:not(.day-cell--filler)", minimum: 14
      assert_selector ".day-cell[data-day='2026-08-19']"
      assert_selector ".tour-badge", text: "Example data"
    end
    assert_selector ".tour-shield", visible: true, wait: 0
    look "step-locked"

    # The page behind is out of reach, however it is asked.
    assert page.evaluate_script("document.querySelector('.shell').inert")
  end

  test "the Example data label is the period pill's height and on the avatar's line" do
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

    assert_selector ".tour-step__watching", text: "This is a preview, so clicks don’t do anything here. The real thing is waiting in your own Diary once the tour is over."
    assert_selector ".tour-step.is-bump-a, .tour-step.is-bump-b"
  end

  test "when the step has played, the card says so, Next shows, and the screen stays locked" do
    begin_the_first_step(quickly: true)
    assert_played(wait: 20)
    assert_button "Next: A single day"
    assert_no_button "Back" # nothing before the first step
    assert_no_selector ".tour-cursor.is-on"
    look "step-watched"

    # Nothing is handed over: the shield stays, so the saved screen answers no one.
    assert_selector ".tour-shield", visible: true, wait: 0
    in_the_stage do
      find(".day-cell[data-day='2026-08-18']", visible: :all).hover
      assert_no_selector ".day-cell[data-day='2026-08-18'] .day-tip", visible: true
    end

    # A click on it nudges the card, and the card keeps one status line: the
    # watching line takes the done line's place, and gives it back.
    slow_down
    find(".tour-shield").click
    assert_selector ".tour-step__watching", text: "This is a preview, so clicks don’t do anything here. The real thing is waiting in your own Diary once the tour is over."
    assert_no_selector ".tour-step__watched", visible: true
    assert_selector ".tour-step.is-bump-a, .tour-step.is-bump-b"
    assert_selector ".tour-step__watched", text: "That’s how it works. Go on when you’re ready.", wait: 8
    assert_no_selector ".tour-step__watching", visible: true
    assert_selector ".tour-shield", visible: true, wait: 0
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
    assert_played(wait: 20)

    in_the_stage do
      assert_equal "/tour/screens/diary_month", page.evaluate_script("window.location.pathname")
      assert_selector ".day-cell[data-day]:not(.day-cell--filler)", minimum: 30
      assert_selector ".day-cell[data-day='2026-08-12'] .tag-chip", text: "Sick"
      assert_no_selector ".paint-panel", visible: true
      assert_no_selector "dialog[open]"
    end
    assert_no_selector ".tour-cursor.is-on"
    assert_selector ".tour-shield", visible: true, wait: 0

    assert_equal [ "GET" ], requests.uniq, "the example asked the server for screens and for nothing else"
    assert_equal before, watched.map(&:count)
  ensure
    ActiveSupport::Notifications.unsubscribe(watching) if watching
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
    assert_played(wait: 20)
    look "play2-watched"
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

  test "the second step opens a day from the Diary and reads it, and the screen stays locked at the end" do
    requests = []
    watching = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |*, payload| requests << payload[:method] }
    begin_the_second_step

    within(".tour-step", visible: true) do
      assert_text "2 of 7"
      assert_text "A single day"
      assert_text "Open a day to see what happened."
    end
    assert_played(wait: 30)
    assert_button "Back"
    assert_button "Next: Patterns"
    assert_no_selector ".tour-cursor.is-on"
    assert_selector ".tour-shield", visible: true, wait: 0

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
    assert_played(wait: 60)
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
      assert_selector "#pattern-time_of_day_highs .pattern__sources .source-row", minimum: 1, wait: 12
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
    caption = find(".tour-cap.is-on", text: /which part of the day is hardest/, wait: 20).text
    in_the_stage do
      weakest = all(".part-tile").min_by { it.find(".part-tile__tir").text.to_i }
      assert_equal "Now let’s check which part of the day is hardest for you. Here, it’s the #{weakest.find(".part-tile__label").text.downcase}.", caption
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

  test "looking at the third step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_third_step(quickly: false)
    [ "Start here", "what Diaberry has noticed", "Open any of these", "Spotted something", "Say what you would like",
      "Start watching", "When one finishes", "Now let’s check which part", "On stress days", "On exercise days",
      "Hide the stress days", "Without those days" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play3-#{i + 1}"
    end
    assert_played(wait: 30)
    look "play3-watched"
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
    assert_played(wait: 60)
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

  test "looking at the fourth step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_fourth_step(quickly: false)
    [ "All your loop", "Changed a setting", "Copy over", "Add why", "Save it", "Months from now" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play4-#{i + 1}"
    end
    assert_played(wait: 30)
    look "play4-watched"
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
    assert_played(wait: 60)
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

  test "looking at the fifth step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_fifth_step(quickly: false)
    [ "Thought of a question", "It waits here", "Tick it off", "Afterwards, note", "You can also turn",
      "Keep the visit", "Every past visit" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play5-#{i + 1}"
    end
    assert_played(wait: 30)
    look "play5-watched"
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
    assert_played(wait: 60)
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

  test "looking at the sixth step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_sixth_step(quickly: false)
    [ "Make a report in one click", "or choose exactly", "Switch any part", "Then make the report",
      "Ready. Save it", "Back to your reports", "It is kept here" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 30
      sleep 1.5
      look "play6-#{i + 1}"
    end
    assert_played(wait: 30)
    look "play6-watched"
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
    assert_played(wait: 90)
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

  test "looking at the seventh step as it plays" do
    skip "set LOOK=<dir> to take the pictures" unless ENV["LOOK"]

    begin_the_seventh_step(quickly: false)
    [ "Someone worries", "Just a name", "Make a private link", "Copy it and send", "Or add a device", "A tablet, a watch",
      "Give it a name", "Then make its link", "Copy the address", "or set it up", "Point its camera" ].each_with_index do |caption, i|
      assert_selector ".tour-cap.is-on", text: caption, wait: 40
      sleep 1.5
      look "play7-#{i + 1}"
    end
    assert_played(wait: 40)
    look "play7-watched"
  end

  test "with Reduced Motion the intro shows both lines at once, the closing lines too, and the cursor jumps instead of gliding" do
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "reduce" } ])

    click_on "Let’s start"
    assert_selector ".tour-screen", text: "To show you around, we’ll use example data.", visible: true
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
    assert_played(wait: 40)
  ensure
    # The browser outlives the test, and so does what it was told to emulate: every
    # animation test after this one would find nothing moving.
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "no-preference" } ])
  end

  test "the keyboard never reaches the stage: Tab moves between the card's controls only, and the frame is out of the tab order while a step is on screen" do
    begin_the_first_step(quickly: true)
    assert_played(wait: 20)

    assert_equal "-1", page.evaluate_script("document.querySelector('.tour-frame__page').getAttribute('tabindex')")

    # Round the whole ring and a little more: the focus is only ever on the card
    # (or nowhere, where the page's own ring ends), never in the frame.
    visited = Array.new(8) do
      page.send_keys(:tab)
      page.evaluate_script(<<~JS)
        (() => {
          const now = document.activeElement
          return { frame: now.tagName === "IFRAME", card: !!now.closest(".tour-step"), label: now.getAttribute("aria-label") || now.textContent.trim() }
        })()
      JS
    end
    assert visited.none? { it["frame"] }, "the focus never goes into the frame: #{visited}"
    assert visited.any? { it["card"] && it["label"] == "Skip the tour" }, "the ✕ is on the ring: #{visited}"
    assert visited.any? { it["card"] && it["label"] == "Next: A single day" }, "Next is on the ring: #{visited}"
  end

  test "nothing in the tour writes anything" do
    watched = [ Tag, DayTag, Question, Experiment, Appointment, Report, Share, Therapy::Sheet, Therapy::Setting, Therapy::Change ]
    before = watched.map(&:count)

    # The cursor presses a good deal in the seven steps (it starts an experiment,
    # keeps a visit, makes a report, adds a person); none of it is written.
    begin_the_first_step(quickly: true)
    assert_played(wait: 20)
    click_on "Next: A single day"
    assert_played(wait: 30)
    click_on "Next: Patterns"
    assert_played(wait: 60)
    click_on "Next: Therapy"
    assert_played(wait: 40)
    click_on "Next: Appointments"
    assert_played(wait: 40)
    click_on "Next: Reports"
    assert_played(wait: 40)
    click_on "Next: Sharing"
    assert_played(wait: 40)
    click_on "Finish"
    assert_selector ".tour-screen", text: "That’s it."

    assert_equal before, watched.map(&:count)
    assert_nil @user.reload.tour_finished_at, "only leaving or finishing for good says it is over"
  end

  test "Back from a played step goes to the step before and plays it again from its start" do
    begin_the_second_step
    assert_played(wait: 30)
    assert_no_selector ".tour-cursor.is-on"

    slow_down # so that the first step is still at its start when it is looked at
    click_on "Back"

    assert_selector ".tour-step", text: "Your days, at a glance."
    assert_no_selector ".tour-step", text: "Open a day to see what happened.", visible: true
    assert_no_button "Next: A single day"
    assert_selector ".tour-shield", visible: true, wait: 0
    in_the_stage do
      assert_selector "div.shell", wait: 8
      assert_equal "/tour/screens/diary", page.evaluate_script("window.location.pathname")
    end
    assert_selector ".tour-cursor.is-on", wait: 8

    quicken
    assert_played(wait: 30)
    assert_no_button "Back"
    click_on "Next: A single day"
    assert_selector ".tour-step", text: "Open a day to see what happened."
  end

  test "Watch again plays the step again from its start" do
    begin_the_fourth_step
    assert_played(wait: 60)
    in_the_stage do
      assert_equal "/tour/screens/therapy_saved", page.evaluate_script("window.location.pathname")
    end
    assert_button "Watch again"
    assert_button "Next: Appointments"
    look "step-watched-again"

    slow_down # so that the step is still at its start when it is looked at
    click_on "Watch again"

    # The keyboard is not left with nothing: the link hid itself, so the card has it.
    assert page.evaluate_script("document.activeElement.classList.contains('tour-step')")
    assert_no_button "Watch again"
    assert_no_button "Next: Appointments"
    assert_selector ".tour-shield", visible: true, wait: 0
    in_the_stage do
      assert_selector "div.shell", wait: 8
      assert_equal "/tour/screens/therapy", page.evaluate_script("window.location.pathname")
      assert_no_selector ".th-section.is-open"
      assert_no_selector "[data-tour=entry-first] .th-entry__why", text: "Sensor was noisy at night"
    end
    assert_selector ".tour-cursor.is-on", wait: 8

    quicken
    assert_played(wait: 60)
    assert_button "Watch again"
    assert_button "Next: Appointments"
    assert_no_selector ".tour-cursor.is-on"
    in_the_stage do
      assert_equal "/tour/screens/therapy_saved", page.evaluate_script("window.location.pathname")
      assert_selector "[data-tour=entry-first] .th-entry__why", text: "Sensor was noisy at night"
    end
    assert_selector ".tour-shield", visible: true, wait: 0
  end

  test "Watch again on a step that ends where it began starts the screen over" do
    begin_the_seventh_step
    assert_played(wait: 90)
    in_the_stage do
      assert_equal "/tour/screens/profile", page.evaluate_script("window.location.pathname")
      assert_selector "#sharing .share-row", count: 4
    end

    slow_down
    click_on "Watch again"

    in_the_stage do
      assert_selector "#sharing .share-row", count: 2, wait: 8
      assert_no_selector "#sharing .share-row__name", text: "Anna"
    end
    assert_no_button "Watch again"

    quicken
    assert_played(wait: 90)
    assert_button "Finish"
    in_the_stage { assert_selector "#sharing .share-row", count: 4 }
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

    assert_selector ".tour-note", text: "The tour will be waiting in Profile whenever you want it."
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
    assert_played(wait: 20)
    click_on "Next: A single day"
    assert_played(wait: 30)
    click_on "Next: Patterns"
    assert_played(wait: 40)
    click_on "Next: Therapy"
    assert_played(wait: 40)
    click_on "Next: Appointments"
    assert_played(wait: 40)
    click_on "Next: Reports"
    assert_played(wait: 40)
    click_on "Next: Sharing"
    assert_played(wait: 40)
    click_on "Finish"

    assert_selector ".tour-screen", text: "That’s it."
    # The second line fades in 2.1 s after the first.
    assert_text "Now back to your own Diary.", wait: 8
    assert_text "Your own data is right where you left it.", wait: 8
    # The button is in the card, with the words it answers, not under it.
    assert_selector ".tour-screen__card .tour-screen__button", text: "Back to my Diary"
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

  # The usual way in: setup ends on the Diary, the tour is offered there, and the
  # button's redirect leads to the page the person is already on. Turbo treats that
  # as a refresh of the page and morphs it, and a morph keeps a permanent element
  # the new page does not draw: the closing screen stayed up, over a page that was
  # now out of reach, and the button did nothing. The test above starts from
  # Patterns, a different address, and cannot see this.
  test "the closing screen's button works when the tour was started on the Diary itself" do
    visit root_path # where setup ends, and where the button leads
    assert_current_path "/"
    begin_the_first_step(quickly: true)
    walk_to_the_closing_screen

    assert_selector ".tour-screen", text: "That’s it."
    assert_text "Your own data is right where you left it.", wait: 8
    assert_selector ".tour-screen__card .tour-screen__button", text: "Back to my Diary"
    click_on "Back to my Diary"

    assert_no_selector "#tour", wait: 8
    assert_no_selector ".tour-screen", visible: true
    assert_not @user.reload.tour_finished_at.nil?
    assert_not page.evaluate_script("document.querySelector('.shell').inert")
    assert_not page.evaluate_script("document.documentElement.classList.contains('is-touring')")

    # The page is theirs: it takes a click.
    click_on "Patterns"
    assert_current_path(/patterns/)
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

  # From the first step, already begun, to the closing screen, each step played
  # out and gone on from.
  def walk_to_the_closing_screen
    [ "A single day", "Patterns", "Therapy", "Appointments", "Reports", "Sharing" ].each do |name|
      assert_played(wait: 40)
      click_on "Next: #{name}"
    end
    assert_played(wait: 40)
    click_on "Finish"
  end

  # The second step, reached the quick way through the first. `quickly: false`
  # gives the second its own pace, so that what it says can be read as it is said.
  def begin_the_second_step(quickly: true)
    begin_the_first_step(quickly: true)
    assert_played(wait: 20)
    slow_down unless quickly
    click_on "Next: A single day"
    assert_selector ".tour-step", text: "Open a day to see what happened."
  end

  # The third step, reached the quick way through the first two. `quickly: false`
  # gives it its own pace.
  def begin_the_third_step(quickly: true)
    begin_the_second_step(quickly: true)
    assert_played(wait: 30)
    slow_down unless quickly
    click_on "Next: Patterns"
    assert_selector ".tour-step", text: "Spot a pattern. Try one change."
  end

  # The fourth step, reached the quick way through the first three.
  def begin_the_fourth_step(quickly: true)
    begin_the_third_step(quickly: true)
    assert_played(wait: 60)
    slow_down unless quickly
    click_on "Next: Therapy"
    assert_selector ".tour-step", text: "Keep track of what you change."
  end

  # The fifth step, reached the quick way through the first four.
  def begin_the_fifth_step(quickly: true)
    begin_the_fourth_step(quickly: true)
    assert_played(wait: 60)
    slow_down unless quickly
    click_on "Next: Appointments"
    assert_selector ".tour-step", text: "Go to your visit prepared."
  end

  # The sixth step, reached the quick way through the first five.
  def begin_the_sixth_step(quickly: true)
    begin_the_fifth_step(quickly: true)
    assert_played(wait: 60)
    slow_down unless quickly
    click_on "Next: Reports"
    assert_selector ".tour-step", text: "A report for your clinic, in one click."
  end

  # The seventh step, reached the quick way through the first six.
  def begin_the_seventh_step(quickly: true)
    begin_the_sixth_step(quickly: true)
    assert_played(wait: 60)
    slow_down unless quickly
    click_on "Next: Sharing"
    assert_selector ".tour-step", text: "Share with the people who worry."
  end

  # The card's line once a step has played, which is also when Next shows.
  def assert_played(wait: 20)
    assert_text "That’s how it works. Go on when you’re ready.", wait: wait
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
