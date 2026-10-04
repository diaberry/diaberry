require "application_system_test_case"

class FilingVisitsTest < ApplicationSystemTestCase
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
    (0...14).each do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      (0...1440).step(30) do |minute|
        rows << { measured_at: midnight + minute.minutes, value_mgdl: 120,
                  source_uid: "a-#{date}-#{minute}", day: date }
      end
    end
    GlucoseReading.import(rows)
    (0...14).each { DayStat.recompute(Current.today - it, user: @user) }
  end

  # An older visit, so the Archive has something in it. Kept on another day
  # because one calendar day holds one visit.
  def seed_older_visit
    Appointment.create!(
      visited_on: Current.today - 200,
      window_start: Current.today - 213, window_end: Current.today - 200,
      period_label: "Last 2 weeks",
      stats_snapshot: { "version" => 2,
                        "tir" => { "target" => 64, "stack" => Glucose::Buckets::KEYS.map { { "key" => it.to_s, "pct" => 20.0 } } },
                        "rows" => [ { "key" => "average", "label" => "Average glucose",
                                      "value" => "8.1", "unit" => "mmol/L", "tone" => "green" } ] },
      questions_text: "An older question", agreed_text: "An older note."
    )
  end

  # The M8 acceptance criterion: the whole round trip.
  test "a visit goes from questions to kept to reopened" do
    visit appointment_desk_path

    within(".questions__add") { fill_in "question[text]", with: "Why do my mornings climb?" }
    click_on "Add"
    assert_selector ".ask-row__text", text: "Why do my mornings climb?"
    assert_text "1 still to ask"

    within(".questions__add") { fill_in "question[text]", with: "Should I change my ratios?" }
    click_on "Add"
    assert_text "2 still to ask"
    assert_text "You'll find these in your clinic report too."

    fill_in "agreed_text", with: "Raise overnight basal by 0.1. Review in three months."
    click_on "Keep this visit"

    assert_text "Kept. Your questions are cleared for next time."
    # The list is empty again, so the count goes with it.
    assert_no_selector ".meta", text: /still to ask/
    assert_text "Last time"
    # With one kept visit there is no Archive: it used to duplicate the record
    # already shown in Last time.
    assert_no_selector ".archive-row"

    # Collapsed by default; the note is behind the toggle.
    assert_no_text "Raise overnight basal by 0.1"
    click_on "See what I noted"
    assert_text "Raise overnight basal by 0.1. Review in three months."

    # The newest visit used to be the only record you could not open in full.
    click_on "See the whole visit, with the numbers I brought"

    assert_selector ".visit__period", text: /Snapshot/
    assert_selector ".stat-card__big b", text: "100"
    assert_selector ".visit-list li", text: "Why do my mornings climb?"
    assert_selector ".visit-list li", text: "Should I change my ratios?"
    assert_selector ".visit-note p", text: "Raise overnight basal by 0.1. Review in three months."
  end

  # ---- the button that reads the room ---------------------------------

  # The live half of the three states is pure CSS, so only a browser can prove
  # it (SPEC §8.5). Asserted by matching the selector that drives
  # the green rather than by reading the painted colour: getComputedStyle
  # reports background-color unreliably here while the card's entry animation is
  # running, and the mechanism is the thing worth locking in — the button has to
  # stay a sibling of the note for CSS alone to reach it.
  test "the keep button turns green the moment the note has anything in it" do
    visit appointment_desk_path

    assert_not keep_button_ready_by_css?

    fill_in "agreed_text", with: "T"

    assert keep_button_ready_by_css?,
           "one keystroke is an invitation to keep the visit, not a validation gate"
  end

  # Add reads the room the same way, but it is not a sibling of its field, so
  # the rule asks the form with `:has()`. That is the one place a browser that
  # fails to restyle the form when the value changes would show, so this reads
  # the painted colour, waiting out the hover transition.
  test "the add button turns green while a question is being typed and plain again once it is added" do
    visit appointment_desk_path
    green = "rgb(107, 160, 118)"

    assert_no_add_button_fill green

    within(".questions__add") { fill_in "question[text]", with: "W" }
    assert_add_button_fill green

    click_on "Add"
    assert_selector ".ask-row__text", text: "W"
    assert_no_add_button_fill green
  end

  test "the add button goes plain again when the typed text is cleared" do
    visit appointment_desk_path

    within(".questions__add") do
      fill_in "question[text]", with: "A"
      fill_in "question[text]", with: ""
    end

    assert_no_add_button_fill "rgb(107, 160, 118)"
  end

  # This half is server-rendered, so the class is the thing to look for.
  test "the keep button turns green once every question is ticked off" do
    visit appointment_desk_path
    [ "One", "Two" ].each do |text|
      within(".questions__add") { fill_in "question[text]", with: text }
      click_on "Add"
      assert_selector ".ask-row__text", text: text
    end

    assert_selector ".pill--keep.is-available"
    assert_no_selector ".pill--keep.is-ready"

    find(".ask-row", text: "One").find(".ask-row__check").click
    assert_selector ".ask-row--done"
    assert_no_selector ".pill--keep.is-ready", visible: :all

    find(".ask-row:not(.ask-row--done)").find(".ask-row__check").click

    assert_no_selector ".meta", text: /still to ask/
    assert_selector ".pill--keep.is-ready"
  end

  test "a visit can be kept with questions alone and no note" do
    visit appointment_desk_path
    within(".questions__add") { fill_in "question[text]", with: "Only a question" }
    click_on "Add"
    find(".ask-row__check").click
    assert_selector ".ask-row--done"

    click_on "Keep this visit"

    assert_text "Kept. Your questions are cleared for next time."
    assert_equal [ "Only a question" ], Appointment.sole.question_lines
  end

  # ---- the list -------------------------------------------------------

  test "a question is edited in place, and Escape puts it back" do
    visit appointment_desk_path
    within(".questions__add") { fill_in "question[text]", with: "First wording" }
    click_on "Add"

    find(".ask-row__text span").click
    field = find(".ask-row__edit input")
    field.fill_in with: "Second wording"
    field.send_keys(:escape)

    assert_selector ".ask-row__text span", text: "First wording"

    find(".ask-row__text span").click
    field = find(".ask-row__edit input")
    field.fill_in with: "Second wording"
    field.send_keys(:enter)

    assert_selector ".ask-row__text span", text: "Second wording"
    assert_equal "Second wording", Question.sole.text
  end

  test "checking a question off strikes it through and leaves the notes alone" do
    visit appointment_desk_path
    within(".questions__add") { fill_in "question[text]", with: "Ask this" }
    click_on "Add"
    # Adding is a round trip that re-renders the desk. Typing before it lands types
    # into the page that is about to be replaced, and the note comes back empty.
    assert_selector ".ask-row__text", text: "Ask this"

    fill_in "agreed_text", with: "Half-written note"
    # Typed, and landed: `fill_in` returns before the browser has processed the
    # last key, and a click dispatched into that gap loses it — the note came
    # back as "Half-written not" once, under a loaded suite. What is being
    # tested is that the *press* leaves the note alone, so the press waits
    # until there is a whole note to leave alone.
    assert_field "agreed_text", with: "Half-written note"
    find(".ask-row__check").click

    assert_selector ".ask-row--done"
    assert_equal "Half-written note", find("textarea[name=agreed_text]").value,
                 "checking a question off must not wipe what is being typed"
  end

  test "questions can be reordered" do
    visit appointment_desk_path
    [ "First", "Second" ].each do |text|
      within(".questions__add") { fill_in "question[text]", with: text }
      click_on "Add"
      assert_selector ".ask-row__text", text: text
    end

    find(".ask-row", text: "Second").find(".ask-row__move").click

    assert_selector ".ask-row:first-of-type", text: "Second"
    assert_equal [ "Second", "First" ], Question.ordered.map(&:text)
  end

  # ---- deleting -------------------------------------------------------

  # Last time had no delete at all, which made the newest visit the one record
  # you could not remove.
  test "last time is deleted in two clicks" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Kept."
    click_on "Keep this visit"

    find(".last-time__remove").click

    assert_selector ".last-time.is-armed .last-time__ask", text: "Really delete?"
    find(".last-time.is-armed .last-time__remove").click

    assert_text "That visit is gone."
    assert_equal 0, Appointment.count
  end

  # A kept visit and a made report are deleted the same way: the ✕ arms, the row
  # asks at its right end in place of its detail line, and the second click does
  # it. The twin of this assertion is in BuildingReportsTest.
  test "an archived visit is deleted in two clicks, the way a report is" do
    seed_older_visit
    visit appointment_desk_path
    fill_in "agreed_text", with: "Today's visit."
    click_on "Keep this visit"

    assert_selector ".archive-row"
    find(".archive-row__remove").click

    assert_selector ".archive-row.is-armed .archive-row__ask", text: "Really delete?"
    assert_no_selector ".archive-row.is-armed .archive-row__tir", visible: true
    find(".archive-row.is-armed .archive-row__remove").click

    assert_no_selector ".archive-row"
    assert_equal 1, Appointment.count, "only the archived one goes"
  end

  # ---- history --------------------------------------------------------

  test "keeping a second visit moves the first into the archive" do
    seed_older_visit
    visit appointment_desk_path

    assert_selector ".last-time__head .meta", text: /Saved/
    assert_no_selector ".archive-row"

    fill_in "agreed_text", with: "Today's visit."
    click_on "Keep this visit"

    assert_text "Archive"
    assert_selector ".archive-row", count: 1
    # The row states the dates it froze, not a label relative to today.
    assert_selector ".archive-row__period", text: /–/
    assert_selector ".archive-row__tir", text: "64% in range"
  end

  test "an archived visit opens its own record" do
    seed_older_visit
    visit appointment_desk_path
    fill_in "agreed_text", with: "Today's visit."
    click_on "Keep this visit"

    find(".archive-row__open").click

    assert_selector ".visit-list li", text: "An older question"
    assert_selector ".visit-note p", text: "An older note."
    assert_selector ".stat-card__big b", text: "64"
  end

  test "asking again from last time puts the question back on the list" do
    visit appointment_desk_path
    within(".questions__add") { fill_in "question[text]", with: "Carry me over" }
    click_on "Add"
    fill_in "agreed_text", with: "Kept."
    click_on "Keep this visit"

    click_on "See what I noted"
    within(".ask-again") { click_on "Ask again" }

    assert_selector ".ask-row__text", text: "Carry me over"
    assert_selector ".ask-again__on", text: "On my list"
  end

  # ---- the frozen record ----------------------------------------------

  # It used to be an editable textarea that autosaved, on a page promising the
  # record would not change.
  test "the note on a kept visit cannot be edited" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "What they told me."
    click_on "Keep this visit"
    click_on "See what I noted"
    click_on "See the whole visit, with the numbers I brought"

    assert_selector ".visit-note p", text: "What they told me."
    assert_no_selector ".card__body textarea"
    assert_no_selector ".card__body form"
  end

  test "the record says so where a section is empty" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Only a note."
    click_on "Keep this visit"
    click_on "See what I noted"
    click_on "See the whole visit, with the numbers I brought"

    assert_selector ".visit-empty", text: "No questions this time."
  end

  test "keeping a visit with nothing to keep says so" do
    visit appointment_desk_path

    click_on "Keep this visit"

    assert_text "Write down what they said, or add a question first."
    assert_equal 0, Appointment.count
  end

  # The hint is laid over the field rather than set as its placeholder, so the
  # wording can shorten when the field does — CSS cannot rewrite placeholder
  # text. Which one shows is a container query on the row, not the viewport: the
  # right rail arrives at 860px and takes 258–320px out of the column, so a wide
  # window can leave the field tighter than a narrow one.
  test "the field's hint shortens when the field has no room for the long one" do
    visit appointment_desk_path

    assert_equal "Something you keep meaning to ask your nurse or doctor", visible_hint
    refute hint_clips?, "the long hint has to fit the field it sits in"

    resize_to(PHONE)
    visit appointment_desk_path

    assert_equal "Something to ask", visible_hint
    refute hint_clips?
  end

  test "typing takes the hint away" do
    visit appointment_desk_path
    within(".questions__add") { fill_in "question[text]", with: "X" }

    assert_nil visible_hint
  end

  # A 49px field beside a 33px button looked like a mistake; they are padded
  # to the same height.
  test "the ask field and its button are the same size" do
    visit appointment_desk_path

    heights = page.evaluate_script(<<~JS)
      (() => {
        const h = s => document.querySelector(s).getBoundingClientRect().height
        return { input: h('.questions__add .input'), add: h('.questions__add .pill') }
      })()
    JS

    assert_in_delta heights["input"], heights["add"], 2
  end

  private

  # Exactly one hint is ever visible; nil once the field has a value.
  def visible_hint
    page.evaluate_script(<<~JS)
      (() => {
        const shown = [...document.querySelectorAll('.ask-field__hint')]
          .filter(h => getComputedStyle(h).display !== 'none')
        return shown.length === 1 ? shown[0].textContent : (shown.length ? 'MORE THAN ONE' : null)
      })()
    JS
  end

  # Measures the hint string against the width it actually has to sit in.
  def hint_clips?
    page.evaluate_script(<<~JS)
      (() => {
        const h = [...document.querySelectorAll('.ask-field__hint')]
          .find(h => getComputedStyle(h).display !== 'none')
        if (!h) return false
        const cs = getComputedStyle(h)
        const c = document.createElement('canvas').getContext('2d')
        c.font = cs.fontSize + ' ' + cs.fontFamily
        const box = h.getBoundingClientRect()
        const inner = box.width - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight)
        return c.measureText(h.textContent).width > inner
      })()
    JS
  end

  # The exact selector app.css uses for the ready state, resolved live against
  # the real DOM: it holds only while the note is non-empty and only while the
  # button is still a following sibling of the note.
  def keep_button_ready_by_css?
    page.evaluate_script(<<~JS)
      !!document.querySelector(
        '.keep-form__note:not(:placeholder-shown) ~ .keep-form__actions .pill--keep'
      )
    JS
  end

  def add_button_fill
    page.evaluate_script(<<~JS)
      getComputedStyle(document.querySelector('.questions__add .pill')).backgroundColor
    JS
  end

  # The fill fades in over the hover transition, so it is waited for rather than
  # read once.
  def assert_add_button_fill(expected)
    page.document.synchronize do
      raise Capybara::ExpectationNotMet, "Add is #{add_button_fill}, not #{expected}" unless add_button_fill == expected
    end
    assert_equal expected, add_button_fill
  end

  def assert_no_add_button_fill(unexpected)
    page.document.synchronize do
      raise Capybara::ExpectationNotMet, "Add is still #{unexpected}" if add_button_fill == unexpected
    end
    assert_not_equal unexpected, add_button_fill
  end

  # ---- door three: test what they told me (SPEC §8.5, §8.4.3) ----------

  test "the link appears with the note, and opens the form without leaving the page" do
    visit appointment_desk_path
    assert_selector ".keep-form"
    assert_no_selector "#test-what-they-said", visible: true

    fill_in "agreed_text", with: "Try 20 minutes of pre-bolus at breakfast. Come back in three months."
    assert_selector "#test-what-they-said", visible: true, text: "Test what they told me"

    despite_a_document_swap { find("#test-what-they-said") }.click

    despite_a_document_swap { assert_selector ".keep-form__experiment .exp-form" }
    # Still on the desk: the whole point of opening it inline.
    assert_text "What they told me"
    assert_equal "Try 20 minutes of pre-bolus at breakfast",
                 find(".exp-form input[name='experiment[text]']").value
    assert_equal "Try 20 minutes of pre-bolus at breakfast. Come back in three months.",
                 find("#agreed_text").value
    assert_selector ".exp-chip.is-on", text: "1 month"
    assert_equal 0, Appointment.count, "it is not a keep"
  end

  # The note is 🔒, so this cannot be a link and has to be a submit — and a
  # submit's answer is a whole-page visit, which landed on the tabs with the
  # card it had just opened somewhere below the fold (user report: "the whole screen
  # again scrolls to the very top... i cannot start creating experiment there").
  test "Test what they told me lands on the form it opened" do
    # Enough of a list to put the form under the fold: on a page that fits, an
    # anchor has nothing to prove.
    8.times { |n| Question.create!(text: "Question number #{n + 1}") }

    visit appointment_desk_path
    fill_in "agreed_text", with: "Try splitting the dinner bolus."
    despite_a_document_swap { find("#test-what-they-said") }.click
    despite_a_document_swap { assert_selector ".exp-form" }
    settle_motion

    # The card scrolls itself in, and smoothly, so this waits for it to settle
    # rather than measuring the first frame of the journey.
    settled = nil
    deadline = Time.current + 3
    loop do
      here = page.evaluate_script("Math.round(window.scrollY)")
      break if here == settled || Time.current > deadline

      settled = here
      sleep 0.1
    end

    assert_operator settled, :>, 100, "the page stayed at the top"

    seen = page.evaluate_script(<<~JS)
      (() => { const box = document.getElementById("experiment-form").getBoundingClientRect()
        return { top: Math.round(box.top), fold: window.innerHeight } })()
    JS

    assert_operator seen["top"], :>=, 0, "the form is above the viewport"
    assert_operator seen["top"], :<, seen["fold"] / 2,
                    "the form is not in the top half of the screen"
    # And the note it came from is still in sight above it.
    assert_operator page.evaluate_script(
      "Math.round(document.getElementById('test-what-they-said').getBoundingClientRect().top)"),
                    :>=, 0, "the note and its buttons scrolled off"
  end

  # The card is opened out of the note, and every way out of it used to come
  # back to an empty box — the thing that had just been turned into an
  # experiment was the thing that disappeared (user report: "can we dont cut anything
  # from what did they change EVEN if we create experiment out of it?").
  test "the note survives making an experiment out of it, and cancelling one" do
    note = "Try splitting the dinner bolus. They also want my ratios looked at."

    visit appointment_desk_path
    fill_in "agreed_text", with: note
    despite_a_document_swap { find("#test-what-they-said") }.click
    despite_a_document_swap { assert_selector ".exp-form" }
    settle_motion

    assert_equal note, find("#agreed_text").value, "the bounce lost it"

    click_on "Cancel"

    assert_no_selector ".exp-form"
    assert_equal note, find("#agreed_text").value, "Cancel lost it"

    despite_a_document_swap { find("#test-what-they-said") }.click
    despite_a_document_swap { assert_selector ".exp-form" }
    settle_motion
    click_on "Start experiment"

    assert_selector ".experiment-line", text: /Experiment started\./
    assert_equal note, find("#agreed_text").value, "saving lost it"
    # Whole, not the first sentence it was prefilled from.
    assert_equal 1, Experiment.count
  end

  test "saving from the desk stays on the desk, with the way to Patterns" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Try splitting the dinner bolus."
    despite_a_document_swap { find("#test-what-they-said") }.click
    despite_a_document_swap { assert_selector ".exp-form" }
    settle_motion

    click_on "Start experiment"

    assert_selector ".experiment-line", text: /Experiment started\./
    assert_selector ".experiment-line__link", text: "See it in Patterns"
    assert_text "What they told me"

    run = Experiment.sole
    assert_equal "appointment", run.source
    assert_equal 30, run.days
    assert_equal "Try splitting the dinner bolus", run.text
    assert_equal "My clinic suggested this.", run.note
  end

  test "cancelling the form leaves the desk as it was" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Try splitting the dinner bolus."
    despite_a_document_swap { find("#test-what-they-said") }.click
    despite_a_document_swap { assert_selector ".exp-form" }
    settle_motion

    click_on "Cancel"

    assert_no_selector ".exp-form"
    assert_text "What they told me"
    assert_equal 0, Experiment.count
  end

  # Enter always submitted; what did not survive was the cursor. Adding replaces
  # the whole `#questions` block, the field is inside it, so the caret landed on
  # `body` and the next question was typed into nothing — which reads exactly
  # like Enter doing nothing (user report: "ENTER doesnt add it, I have to click
  # Add").
  test "Enter adds a question and leaves the cursor where it was" do
    visit appointment_desk_path

    field = find("input[name='question[text]']")
    field.set("Why do my mornings climb?")
    field.send_keys(:enter)

    assert_selector ".ask-row__text", text: "Why do my mornings climb?"
    assert_equal "question[text]", page.evaluate_script("document.activeElement.name"),
                 "the cursor left the field"

    # And so the next one can simply be typed, with no click in between.
    page.driver.browser.action.send_keys("Should I change my ratios?").send_keys(:enter).perform

    assert_selector ".ask-row__text", text: "Should I change my ratios?"
    assert_equal 2, Question.count
  end

  # Every hint in the app is one colour. The ask field's is a span rather than a
  # `placeholder` attribute — it has to shorten itself on a narrow row and CSS
  # cannot rewrite placeholder text — and it had been given `--ink-400` while
  # every real placeholder was left to the browser. Same lightness, warmer, and
  # a browser that mixes its default from the field's own text colour draws them
  # visibly apart (user report: "different alpha/color than what did they change").
  test "the question hint and the note's placeholder are the same colour" do
    visit appointment_desk_path

    hint = page.evaluate_script(
      "getComputedStyle(document.querySelector('.ask-field__hint--long')).color")
    placeholder = page.evaluate_script(
      "getComputedStyle(document.querySelector('.keep-form__note'), '::placeholder').color")

    assert_equal placeholder, hint
  end

  # The list is replaced by a turbo stream, so a moved row used to arrive
  # somewhere else with no travel at all — user report: "I cannot tell when I move
  # todo up in the list... the text just goes and blinks to the top".
  test "moving a question up slides it there" do
    %w[First Second Third].each { Question.create!(text: it) }
    visit appointment_desk_path

    last = Question.ordered.last
    page.execute_script(<<~JS)
      window.__slide = []
      const tick = () => {
        const row = document.getElementById("question-#{last.id}")
        const box = row && new DOMMatrix(getComputedStyle(row).transform)
        window.__slide.push(box ? Math.round(box.m42) : 0)
        if (window.__slide.length < 40) requestAnimationFrame(tick)
      }
      document.querySelectorAll(".ask-row__move").forEach((button) =>
        button.addEventListener("click", () => requestAnimationFrame(tick)))
    JS

    within("#question-#{last.id}") { find(".ask-row__move").click }

    # Waited for on the page before it is asked of the database: the click is
    # a stream render, and `pluck` does not wait for anything.
    assert_selector ".ask-row:nth-child(2)", text: "Third"
    assert_equal %w[First Third Second], Question.ordered.pluck(:text)

    deadline = Time.current + 3
    sleep 0.05 while page.evaluate_script("window.__slide.length") < 40 && Time.current < deadline
    slide = page.evaluate_script("window.__slide")

    # It starts where it was — a row height below — and eases up to nothing.
    assert_operator slide.max, :>, 20, "the row did not start from where it was: #{slide.inspect}"
    assert_operator slide.count { |y| y.positive? }, :>=, 4,
                    "the row jumped rather than slid: #{slide.inspect}"
    assert_equal 0, slide.last
  end

  # ---- what opens, opens (SPEC §8.5) ----------------------------------

  # The same expansion the Therapy sheet and the report builder use: last
  # time's note grows into place instead of appearing at full height, and
  # collapses on the way out rather than vanishing.
  test "last time's panel grows into place, and collapses on the way out" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "What they told me."
    click_on "Keep this visit"
    assert_selector ".last-time"

    watch_height(".last-time__panel")
    click_on "See what I noted"
    assert_selector ".ask-again, .visit-note", visible: true
    sleep 0.6
    grew_through_the_middle "the panel appeared at full height"

    watch_height(".last-time__panel")
    click_on "Hide"
    assert_no_selector ".visit-note", visible: true
    sleep 0.6
    grew_through_the_middle "the panel vanished in one frame"
  end
end
