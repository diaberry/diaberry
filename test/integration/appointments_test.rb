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

  test "the desk shows the list, the notes box and nothing else until there is history" do
    get appointment_desk_path

    assert_response :success
    assert_select ".tabs a[aria-current=page]", text: "Appointments"
    assert_select ".page-title", text: "What I want to ask"
    # The count appears once there is something to count, as in the prototype.
    assert_select ".meta", text: /to ask/, count: 0
    assert_select "textarea[name=agreed_text]"
    assert_select ".section-rule span", text: "Last time", count: 0
    assert_select ".section-rule span", text: "Visits I have filed", count: 0
  end

  test "a question is added, counted, edited, checked off and removed" do
    post questions_path, params: { question: { text: "Why do I run high after dinner?" } }

    get appointment_desk_path
    assert_select ".ask-row__text span", text: "Why do I run high after dinner?"
    assert_select ".meta", text: "1 to ask"

    question = Question.sole
    patch question_path(question), params: { question: { text: "Why the dinner spike?" } }
    assert_equal "Why the dinner spike?", question.reload.text

    patch question_path(question), params: { question: { done: true } }
    assert question.reload.done
    get appointment_desk_path
    assert_select ".ask-row--done"
    # Still counted, now as none left to ask.
    assert_select ".meta", text: "0 to ask"

    assert_difference "Question.count", -1 do
      delete question_path(question)
    end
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

  test "a question mutation replaces only the list, so typed notes survive" do
    post questions_path, params: { question: { text: "Keep me" } }

    patch question_path(Question.sole), params: { question: { done: true } }, as: :turbo_stream

    assert_response :success
    assert_match "questions", response.body
    assert_no_match "after-visit", response.body
  end

  # ---- archiving -------------------------------------------------------

  test "archiving freezes the numbers, the questions and the note" do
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
    assert_equal "100%", visit.stats.find { it[:label] == "Time in range" }[:value]
    assert_equal "6.7 mmol/L", visit.stats.find { it[:label] == "Average glucose" }[:value]

    assert_equal 0, Question.count, "the list is cleared for next time"
    assert_redirected_to appointment_desk_path(length: 14)
  end

  # The M8 acceptance criterion.
  test "an archived visit's numbers never move again" do
    post appointments_path, params: { agreed_text: "Filed.", length: 14 }
    frozen = Appointment.sole.stats_snapshot

    # the data underneath changes completely
    GlucoseReading.update_all(value_mgdl: 300)
    DayStat.find_each { DayStat.recompute(it.day, user: @user) }

    assert_equal frozen, Appointment.sole.reload.stats_snapshot
    assert_equal "100%", Appointment.sole.stats.find { it[:label] == "Time in range" }[:value]

    get appointment_path(Appointment.sole)
    assert_select ".snapshot-tile b", text: "100%"
    assert_select ".meta", text: /They will not change/
  end

  test "archiving with nothing to file is refused" do
    assert_no_difference "Appointment.count" do
      post appointments_path, params: { agreed_text: "  ", length: 14 }
    end

    assert_redirected_to appointment_desk_path(length: 14)
    assert_match(/Write down what they said/, flash[:alert])
  end

  test "archiving with only questions and no note is allowed" do
    post questions_path, params: { question: { text: "Just this" } }

    assert_difference "Appointment.count", 1 do
      post appointments_path, params: { agreed_text: "", length: 14 }
    end

    assert_equal "Just this", Appointment.sole.questions_text
  end

  test "the period label follows the window the desk was showing" do
    post appointments_path, params: { agreed_text: "Filed.", length: 90 }

    assert_equal "Last 3 months", Appointment.sole.period_label
  end

  # ---- what happened last time ----------------------------------------

  test "last time shows the note and offers to ask again" do
    post questions_path, params: { question: { text: "Ask about mornings" } }
    post appointments_path, params: { agreed_text: "Try a later dinner bolus.", length: 14 }

    get appointment_desk_path

    assert_select ".section-rule span", text: "Last time"
    assert_select ".page-title", text: /You saw them on 21 August 2026/
    assert_select ".note-text", text: "Try a later dinner bolus."
    assert_select ".ask-again span", text: "Ask about mornings"
    assert_select ".ask-again form[action^=?]", "/questions", minimum: 1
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

  test "filed visits are listed newest first and can be opened" do
    post appointments_path, params: { agreed_text: "Older.", length: 14 }
    Appointment.sole.update!(visited_on: TODAY - 200)
    post appointments_path, params: { agreed_text: "Newer.", length: 14 }

    get appointment_desk_path

    assert_select ".section-rule span", text: "Visits I have filed"
    rows = css_select(".archive-row__date").map(&:text).map(&:strip)
    assert_equal [ "21 Aug 2026", "2 Feb 2026" ], rows
  end

  test "a filed visit can be deleted" do
    post appointments_path, params: { agreed_text: "Filed.", length: 14 }

    assert_difference "Appointment.count", -1 do
      delete appointment_path(Appointment.sole)
    end

    # destroy has no window of its own, so it lands on the desk's default
    assert_redirected_to appointment_desk_path
  end

  test "the agreed note stays editable after filing, and autosaves" do
    post appointments_path, params: { agreed_text: "First thought.", length: 14 }
    visit = Appointment.sole

    patch appointment_path(visit), params: { appointment: { agreed_text: "Second thought." } },
          as: :turbo_stream

    assert_response :no_content
    assert_equal "Second thought.", visit.reload.agreed_text
  end

  test "the questions on a filed visit are read-only" do
    post questions_path, params: { question: { text: "Frozen question" } }
    post appointments_path, params: { agreed_text: "Filed.", length: 14 }

    get appointment_path(Appointment.sole)

    assert_select ".asked-line span", text: "Frozen question"
    assert_select ".asked-line form", 0
  end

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

    assert_select "input[name='question[text]'][placeholder=?]", "Add question for your clinician"
    assert_select ".section-rule span", text: "After the clinic visit"
  end

  # An empty column child still takes a gap, which left a hole between the
  # heading and the field.
  test "an empty list leaves nothing behind" do
    get appointment_desk_path

    assert_select "#questions .stack-2", 0
  end
end
