require "test_helper"

class AppointmentsTest < ActionDispatch::IntegrationTest
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
    seed_fortnight
  end

  teardown { travel_back }

  def seed_fortnight(value: 120)
    (0...14).each do |back|
      date = TODAY - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import((0...1440).step(30).map { |minute|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      Treatment.import([ { occurred_at: midnight + 8.hours, day: date, kind: "bolus",
                           insulin: 6.0, source_uid: "b-#{date}" } ])
      DayStat.recompute(date, user: @user)
    end
  end

  # ---- the list --------------------------------------------------------

  test "the desk shows the two writing surfaces and nothing else until there is history" do
    get appointment_desk_path

    assert_response :success
    assert_select ".tabs a[aria-current=page]", text: "Appointments"
    assert_select ".page-title", text: "What I want to ask"
    assert_select ".page-title", text: "What they told me"
    # The count appears once there is something to count, as in the design.
    assert_select ".meta", text: /to ask/, count: 0
    assert_select "textarea[name=agreed_text]"
    assert_select ".section-rule span", text: "Last time", count: 0
    assert_select ".section-rule span", text: "Archive", count: 0
  end

  # Questions before the visit, the note straight after, history below both.
  test "the page order follows the day" do
    post questions_path, params: { question: { text: "Ask about mornings" } }
    post appointments_path, params: { agreed_text: "Noted.", length: 14 }

    get appointment_desk_path

    body = response.body
    assert_operator body.index("What I want to ask"), :<, body.index("What they told me")
    assert_operator body.index("What they told me"), :<, body.index("Last time")
  end

  test "a question is added, counted, edited, checked off and removed" do
    post questions_path, params: { question: { text: "Why do I run high after dinner?" } }

    get appointment_desk_path
    assert_select ".ask-row__text span", text: "Why do I run high after dinner?"
    assert_select ".meta", text: "1 still to ask"

    question = Question.sole
    patch question_path(question), params: { question: { text: "Why the dinner spike?" } }
    assert_equal "Why the dinner spike?", question.reload.text

    patch question_path(question), params: { question: { done: true } }
    assert question.reload.done
    get appointment_desk_path
    assert_select ".ask-row--done"
    # At zero the counter goes entirely: "0 still to ask" is a number reporting
    # the absence of work.
    assert_select ".meta", text: /still to ask/, count: 0

    assert_difference "Question.count", -1 do
      delete question_path(question)
    end
  end

  # The print user needs to know the list travels onto the report.
  test "the export line appears only once there is a question" do
    get appointment_desk_path
    assert_select ".questions__export", 0

    post questions_path, params: { question: { text: "Ask about mornings" } }

    get appointment_desk_path
    assert_select ".questions__export", text: "You'll find these in your clinic report too."
  end

  # The clinic preset already ships with the questions section on, so the link
  # turned on something already on and implied it was optional.
  test "the desk no longer offers to add questions to reports" do
    post questions_path, params: { question: { text: "Ask about mornings" } }

    get appointment_desk_path

    assert_select "a", text: "Add to reports", count: 0
  end

  test "editing a question to nothing removes it" do
    post questions_path, params: { question: { text: "Something" } }

    assert_difference "Question.count", -1 do
      patch question_path(Question.sole), params: { question: { text: "   " } }
    end
  end

  test "questions can be moved up the list" do
    post questions_path, params: { question: { text: "First" } }
    post questions_path, params: { question: { text: "Second" } }

    patch move_question_path(Question.ordered.last)

    assert_equal [ "Second", "First" ], Question.ordered.map(&:text)
  end

  test "a question mutation replaces the list and the button, so a typed note survives" do
    post questions_path, params: { question: { text: "Keep me" } }

    patch question_path(Question.sole), params: { question: { done: true } }, as: :turbo_stream

    assert_response :success
    assert_match "questions", response.body
    assert_match "keep-visit", response.body
    assert_no_match "textarea", response.body
  end

  # ---- "Keep this visit" and its three states --------------------------

  test "the keep button is inert with nothing to keep" do
    get appointment_desk_path

    assert_select "input.pill--keep"
    assert_select "input.pill--keep.is-available", 0
    assert_select "input.pill--keep.is-ready", 0
  end

  test "the keep button becomes available once a question exists" do
    post questions_path, params: { question: { text: "Ask about mornings" } }

    get appointment_desk_path

    assert_select "input.pill--keep.is-available"
    assert_select "input.pill--keep.is-ready", 0
  end

  test "the keep button turns ready once every question is ticked off" do
    post questions_path, params: { question: { text: "One" } }
    post questions_path, params: { question: { text: "Two" } }
    Question.ordered.each { patch question_path(it), params: { question: { done: true } } }

    get appointment_desk_path

    assert_select "input.pill--keep.is-ready"
  end

  # Never disabled: the inert look is cosmetic, so the controller has to guard.
  test "the keep button is never disabled" do
    get appointment_desk_path

    assert_select "input.pill--keep[disabled]", 0
  end

  # ---- keeping a visit -------------------------------------------------

  test "keeping a visit freezes the numbers, the questions and the note" do
    post questions_path, params: { question: { text: "Ask about mornings" } }
    post questions_path, params: { question: { text: "Ask about basal" } }

    assert_difference "Appointment.count", 1 do
      post appointments_path, params: { agreed_text: "Increase basal overnight.", length: 14 }
    end

    visit = Appointment.sole
    assert_equal TODAY, visit.visited_on
    assert_equal "Last 2 weeks", visit.period_label
    assert_equal "Increase basal overnight.", visit.agreed_text
    assert_equal [ "Ask about mornings", "Ask about basal" ], visit.question_lines
    assert_equal 100, visit.snapshot.tir_target
    assert_equal "6.7", card_value(visit, "Average glucose")
    assert_equal "mmol/L", card_unit(visit, "Average glucose")

    assert_equal 0, Question.count, "the list is cleared for next time"
    assert_redirected_to appointment_desk_path(length: 14)
  end

  # The pill used to read "Last 2 weeks" — relative to today, and therefore
  # false on any record older than the window it names.
  test "keeping a visit stores the real dates of the window it froze" do
    post appointments_path, params: { agreed_text: "Kept.", length: 14 }

    visit = Appointment.sole
    assert_equal TODAY - 13, visit.window_start
    assert_equal TODAY, visit.window_end
    assert_equal "8 – 21 Aug", visit.snapshot.period
  end

  # The M8 acceptance criterion.
  test "a kept visit's numbers never move again" do
    post appointments_path, params: { agreed_text: "Kept.", length: 14 }
    frozen = Appointment.sole.stats_snapshot

    # the data underneath changes completely
    GlucoseReading.update_all(value_mgdl: 300)
    DayStat.find_each { DayStat.recompute(it.day, user: @user) }

    assert_equal frozen, Appointment.sole.reload.stats_snapshot
    assert_equal 100, Appointment.sole.snapshot.tir_target

    get appointment_path(Appointment.sole)
    assert_select ".stat-card__big b", text: "100"
  end

  test "keeping a visit with nothing to keep is refused" do
    assert_no_difference "Appointment.count" do
      post appointments_path, params: { agreed_text: "  ", length: 14 }
    end

    assert_redirected_to appointment_desk_path(length: 14)
    assert_match(/Write down what they said/, flash[:alert])
  end

  test "keeping a visit with only questions and no note is allowed" do
    post questions_path, params: { question: { text: "Just this" } }

    assert_difference "Appointment.count", 1 do
      post appointments_path, params: { agreed_text: "", length: 14 }
    end

    assert_equal "Just this", Appointment.sole.questions_text
  end

  test "the period label follows the window the desk was showing" do
    post appointments_path, params: { agreed_text: "Kept.", length: 90 }

    assert_equal "Last 3 months", Appointment.sole.period_label
  end

  # ---- one visit per day -----------------------------------------------

  test "keeping a second visit on the same day amends the first" do
    post appointments_path, params: { agreed_text: "First thought.", length: 14 }

    assert_no_difference "Appointment.count" do
      post appointments_path, params: { agreed_text: "Second thought.", length: 14 }
    end

    assert_equal "First thought.\nSecond thought.", Appointment.sole.agreed_text
    assert_match(/Added to today's visit/, flash[:notice])
  end

  test "amending a visit adds its questions without moving the numbers" do
    post questions_path, params: { question: { text: "First question" } }
    post appointments_path, params: { agreed_text: "First.", length: 14 }
    frozen = Appointment.sole.stats_snapshot

    post questions_path, params: { question: { text: "Second question" } }
    # A longer window would freeze different numbers if the amend re-froze them.
    post appointments_path, params: { agreed_text: "", length: 90 }

    visit = Appointment.sole
    assert_equal [ "First question", "Second question" ], visit.question_lines
    assert_equal frozen, visit.stats_snapshot, "the numbers a visit brought do not move"
    assert_equal TODAY, visit.visited_on
  end

  test "a visit kept on a later day is its own record" do
    post appointments_path, params: { agreed_text: "Yesterday.", length: 14 }
    travel_to Time.utc(2026, 8, 22, 12)

    assert_difference "Appointment.count", 1 do
      post appointments_path, params: { agreed_text: "Today.", length: 14 }
    end
  end

  # ---- what happened last time ----------------------------------------

  test "last time shows the date, the note and an offer to ask again" do
    post questions_path, params: { question: { text: "Ask about mornings" } }
    post appointments_path, params: { agreed_text: "Try a later dinner bolus.", length: 14 }

    get appointment_desk_path

    assert_select ".section-rule span", text: "Last time"
    # "Saved", not "You saw them on": the stamp is the day it was written up.
    assert_select ".last-time__head .meta", text: "Saved 21 Aug 2026"
    assert_select ".visit-note p", text: "Try a later dinner bolus."
    assert_select ".ask-again__text", text: "Ask about mornings"
    assert_select ".ask-again form[action^=?]", "/questions", minimum: 1
  end

  # Collapsed by default: after the first visit this is history, and history
  # should not be the tallest thing on the screen.
  test "last time starts collapsed and offers the whole record" do
    post appointments_path, params: { agreed_text: "Noted.", length: 14 }

    get appointment_desk_path

    assert_select ".last-time__panel[hidden]"
    assert_select "[data-disclosure-target=toggle]", text: "See what I noted"
    assert_select ".last-time__panel a", text: "See the whole visit, with the numbers I brought"
  end

  # The newest visit used to be the only one you could not delete.
  test "last time can be deleted" do
    post appointments_path, params: { agreed_text: "Noted.", length: 14 }

    get appointment_desk_path
    assert_select ".last-time [data-controller~=confirm-twice] .last-time__remove", 0
    assert_select ".last-time[data-controller~=confirm-twice] .last-time__remove"

    assert_difference "Appointment.count", -1 do
      delete appointment_path(Appointment.sole)
    end
  end

  test "asking again puts the question back and says so" do
    post questions_path, params: { question: { text: "Ask about mornings" } }
    post appointments_path, params: { agreed_text: "Noted.", length: 14 }

    assert_difference "Question.count", 1 do
      post questions_path, params: { question: { text: "Ask about mornings" } }
    end

    get appointment_desk_path
    assert_select ".ask-again__on", text: "On my list"
  end

  # ---- the archive -----------------------------------------------------

  # It used to list every visit including the newest, so with one kept visit the
  # same record appeared twice on one screen.
  test "the archive holds everything older than last time" do
    post appointments_path, params: { agreed_text: "Older.", length: 14 }
    Appointment.sole.update!(visited_on: TODAY - 200)
    post appointments_path, params: { agreed_text: "Newer.", length: 14 }

    get appointment_desk_path

    assert_select ".section-rule span", text: "Archive"
    assert_select ".last-time__head .meta", text: "Saved 21 Aug 2026"
    rows = css_select(".archive-row__date").map(&:text).map(&:strip)
    assert_equal [ "2 Feb 2026" ], rows, "the newest visit belongs to Last time"
  end

  test "the archive stays hidden while there is only one kept visit" do
    post appointments_path, params: { agreed_text: "Only one.", length: 14 }

    get appointment_desk_path

    assert_select ".section-rule span", text: "Archive", count: 0
    assert_select ".archive-row", 0
  end

  # The row showed the span label it was filed with, which is the same mistake
  # the snapshot pill was changed to fix.
  test "an archive row shows the dates it froze, not a label relative to today" do
    post appointments_path, params: { agreed_text: "Older.", length: 14 }
    Appointment.sole.update!(visited_on: TODAY - 200)
    post appointments_path, params: { agreed_text: "Newer.", length: 14 }

    get appointment_desk_path

    assert_select ".archive-row__period", text: "8 – 21 Aug"
    assert_select ".archive-row__period", text: "Last 2 weeks", count: 0
    assert_select ".archive-row__tir", text: "100% in range"
  end

  test "a kept visit can be deleted" do
    post appointments_path, params: { agreed_text: "Kept.", length: 14 }

    assert_difference "Appointment.count", -1 do
      delete appointment_path(Appointment.sole)
    end

    # destroy has no window of its own, so it lands on the desk's default
    assert_redirected_to appointment_desk_path
  end

  # ---- the record -----------------------------------------------------

  test "the record puts the words above the numbers" do
    post questions_path, params: { question: { text: "Frozen question" } }
    post appointments_path, params: { agreed_text: "What they said.", length: 14 }

    get appointment_path(Appointment.sole)

    body = response.body
    assert_operator body.index("What I asked"), :<, body.index("Time in range")
    assert_select ".visit-list li", text: "Frozen question"
    assert_select ".visit-note p", text: "What they said."
    assert_select ".visit__period", text: "Snapshot 8 – 21 Aug"
    # The frozen presentation says it; the sentence did not have to.
    assert_select ".meta", text: /They will not change/, count: 0
  end

  test "the record is frozen — there is no way to edit the note" do
    post appointments_path, params: { agreed_text: "First thought.", length: 14 }
    visit = Appointment.sole

    get appointment_path(visit)
    # Scoped to the record itself: the layout has forms of its own.
    assert_select ".card__body textarea", 0
    assert_select ".card__body form", 0

    # There is no PATCH route to reach any more.
    patch appointment_path(visit), params: { appointment: { agreed_text: "Rewritten." } }
    assert_response :not_found
    assert_equal "First thought.", visit.reload.agreed_text
  end

  test "the record says so when a section is empty, rather than leaving a hole" do
    post appointments_path, params: { agreed_text: "Only a note.", length: 14 }

    get appointment_path(Appointment.sole)

    assert_select ".visit-empty", text: "No questions this time."
  end

  test "the record says so when nothing was written down" do
    post questions_path, params: { question: { text: "Only a question" } }
    post appointments_path, params: { agreed_text: "", length: 14 }

    get appointment_path(Appointment.sole)

    assert_select ".visit-empty", text: "Nothing written down this time."
  end

  # ---- the statistics -------------------------------------------------

  # The wide card takes the place the carbs card would have had.
  test "a visit from someone who does not count carbs gets the wide insulin card" do
    @user.update!(count_carbs: false)

    post appointments_path, params: { agreed_text: "Kept.", length: 14 }
    snapshot = Appointment.sole.snapshot

    assert snapshot.wide_insulin?
    assert_not snapshot.carbs?
    assert_equal %w[Average\ glucose Variability Sensor\ wear], snapshot.cards.map(&:label)

    get appointment_path(Appointment.sole)
    assert_select ".stat-card--insulin .legend--left"
    assert_select ".stat-card--insulin", text: /Average insulin/
  end

  test "a visit from someone who counts carbs gets a carbs card and a compact insulin card" do
    @user.update!(count_carbs: true)

    post appointments_path, params: { agreed_text: "Kept.", length: 14 }
    snapshot = Appointment.sole.snapshot

    assert_not snapshot.wide_insulin?
    assert snapshot.carbs?
    assert_includes snapshot.cards.map(&:label), "Average insulin"
    assert_includes snapshot.cards.map(&:label), "Average carbs"

    get appointment_path(Appointment.sole)
    assert_select ".stat-card--insulin", 0
    assert_select ".stat-card__number--carb"
  end

  # An absent metric is absent, not zero: "0%" in orange reads as a bad result
  # invented out of missing data.
  test "a metric with no data behind it is left out rather than frozen as zero" do
    post appointments_path, params: { agreed_text: "Kept.", length: 14 }

    labels = Appointment.sole.snapshot.cards.map(&:label)

    assert_not_includes labels, "Time in automated", "no automated delivery was recorded"
    assert_not_includes labels, "Average carbs", "this user does not count carbs"
  end

  test "the record colours variability against the 36% threshold" do
    post appointments_path, params: { agreed_text: "Kept.", length: 14 }

    card = Appointment.sole.snapshot.cards.find { it.label == "Variability" }

    assert_equal "green", card.tone, "a flat fortnight is well inside 36%"
  end

  # ---- the rest -------------------------------------------------------

  test "the appointment text is encrypted at rest" do
    post questions_path, params: { question: { text: "A private worry" } }
    post appointments_path, params: { agreed_text: "A private answer", length: 14 }

    raw = Appointment.connection.select_one(
      "SELECT questions_text, agreed_text FROM appointments WHERE id = #{Appointment.sole.id}"
    )

    assert_no_match(/private worry/, raw["questions_text"].to_s)
    assert_no_match(/private answer/, raw["agreed_text"].to_s)
  end

  test "the desk needs a session" do
    delete session_path

    get appointment_desk_path

    assert_redirected_to new_session_path
  end

  # Chrome was offering its own saved-values bubble over the page.
  test "the desk's fields do not ask the browser for suggestions" do
    get appointment_desk_path

    assert_select "input[name='question[text]'][autocomplete=off]"
    assert_select "textarea[name=agreed_text][autocomplete=off]"
  end

  test "the desk says what it wants in the words we chose" do
    get appointment_desk_path

    # The field's hint is an overlaid span, not a placeholder, so the wording can
    # shorten when the field does. Both are always in the markup; CSS picks one.
    assert_select ".ask-field__hint--long", text: "Something you keep meaning to ask your nurse or doctor"
    assert_select ".ask-field__hint--short", text: "Something to ask"
    assert_select "input[name='question[text]'][aria-label=?]", "A new question"
    assert_select "textarea[name=agreed_text][placeholder=?]",
                  "What did they change, and what do you want to remember they said?"
    assert_select "input.pill--keep[value=?]", "Keep this visit"
  end

  # An empty column child still takes a gap, which left a hole between the
  # heading and the field.
  test "an empty list leaves nothing behind" do
    get appointment_desk_path

    assert_select "#questions .stack-2", 0
  end

  private

  def card_value(visit, label) = visit.snapshot.cards.find { it.label == label }&.value
  def card_unit(visit, label) = visit.snapshot.cards.find { it.label == label }&.unit

  # ---- door three: test what they told me (SPEC §8.5, §8.4.3) ----------

  def test_what_they_said(note)
    post appointments_path, params: { agreed_text: note, test: "1", length: 14 }
  end

  test "the link is on the keep row, and hidden until the note has something in it" do
    get appointment_desk_path

    assert_select "#test-what-they-said", text: "Test what they told me"
    # Beside Keep this visit, and a sibling of the note — which is what lets
    # CSS alone decide whether it shows.
    assert_select ".keep-form__actions #test-what-they-said"
    assert_select ".keep-form__actions #keep-visit"
    # Whether it shows is CSS on the note's own placeholder state: the server
    # cannot know what is half-typed, and a round trip to find out would be one.
    assert_select ".keep-form__note[placeholder]"
  end

  test "it does not keep the visit; it opens the form under the note" do
    assert_no_difference "Appointment.count" do
      test_what_they_said("Try 20 minutes of pre-bolus at breakfast. Come back in three months.")
    end

    assert_redirected_to appointment_desk_path(length: 14, experiment: "new")
    follow_redirect!

    assert_select ".keep-form__experiment .exp-form"
    assert_select ".exp-form input[name=?][value=?]", "experiment[text]",
                  "Try 20 minutes of pre-bolus at breakfast"
    assert_select ".exp-form input[name=?][value=?]", "experiment[note]",
                  "My clinic suggested this."
    assert_select ".exp-chip.is-on span", text: "the whole day"
    assert_select ".exp-chip.is-on span", text: "1 month"
    assert_select "input[name=?][value=?]", "experiment[source]", "appointment"
    assert_select "input[name=back][value=?]", "appointment_desk"
  end

  test "the note is still in the textarea when the form opens" do
    note = "Try 20 minutes of pre-bolus at breakfast. Come back in three months."
    test_what_they_said(note)
    follow_redirect!

    assert_select "textarea#agreed_text", text: note
  end

  test "the prefill is the first sentence, however the note is written" do
    { "Try pre-bolusing at breakfast. And come back in three months." =>
        "Try pre-bolusing at breakfast",
      "Try pre-bolusing at breakfast\nCome back in three months" =>
        "Try pre-bolusing at breakfast",
      "  Try pre-bolusing at breakfast  " => "Try pre-bolusing at breakfast",
      "No full stop at all" => "No full stop at all" }.each do |note, expected|
      test_what_they_said(note)
      follow_redirect!

      assert_select ".exp-form input[name=?][value=?]", "experiment[text]", expected
    end
  end

  test "a long first sentence is cut at seventy, with an ellipsis" do
    # Seventy-two characters exactly: still whole.
    exact = "a" * 72
    test_what_they_said(exact)
    follow_redirect!
    assert_select ".exp-form input[name=?][value=?]", "experiment[text]", exact

    test_what_they_said("b" * 73)
    follow_redirect!
    assert_select ".exp-form input[name=?][value=?]", "experiment[text]", "#{'b' * 70}…"
  end

  test "an empty note opens the form with nothing in it rather than erroring" do
    test_what_they_said("")

    assert_response :redirect
    follow_redirect!
    assert_select ".keep-form__experiment .exp-form"
  end

  test "saving from the desk stores the door and lands back on it" do
    test_what_they_said("Try 20 minutes of pre-bolus at breakfast.")
    follow_redirect!

    assert_difference "Experiment.count", 1 do
      post experiments_path, params: { experiment: { text: "Try 20 minutes of pre-bolus at breakfast",
                                                     note: "My clinic suggested this.",
                                                     window: "all", days: 30,
                                                     source: "appointment" },
                                       back: "appointment_desk", length: 14 }
    end

    run = Experiment.sole
    assert_equal "appointment", run.source
    assert_equal 30, run.days
    assert_equal "all", run.window
    assert_equal "My clinic suggested this.", run.note
    assert_nil run.appointment_id, "this release opens the door from the desk, where no visit exists"

    assert_redirected_to appointment_desk_path(length: 14)
    assert flash[:experiment_started]["see_it"], "the way back to the tab that answers"

    follow_redirect!
    assert_select ".experiment-line__link", text: "See it in Patterns"
  end

  test "the form is only there when it was asked for" do
    get appointment_desk_path

    assert_select ".keep-form__experiment", false
    assert_select ".exp-form", false
  end

  test "keeping the visit still works, and does not open a form" do
    assert_difference "Appointment.count", 1 do
      post appointments_path, params: { agreed_text: "They said to come back in three months.",
                                        length: 14 }
    end

    follow_redirect!
    assert_select ".exp-form", false
  end
end
