require "application_system_test_case"

class FilingVisitsTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_days
    enrol_a_second_device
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

  # The M8 acceptance criterion: the whole round trip.
  test "a visit goes from questions to filed to reopened" do
    visit appointment_desk_path

    within(".questions__add") { fill_in "question[text]", with: "Why do my mornings climb?" }
    click_on "Add"
    assert_selector ".ask-row__text", text: "Why do my mornings climb?"
    assert_text "1 to ask"

    within(".questions__add") { fill_in "question[text]", with: "Should I change my ratios?" }
    click_on "Add"
    assert_text "2 to ask"

    fill_in "agreed_text", with: "Raise overnight basal by 0.1. Review in three months."
    click_on "Archive"

    assert_text "Filed. Your questions are cleared for next time."
    # The list is empty again, so the count goes with it.
    assert_no_selector ".meta", text: /to ask/
    assert_text "Last time"
    assert_text "Raise overnight basal by 0.1. Review in three months."
    assert_text "Visits I have filed"

    find(".archive-row__open").click

    assert_text "You saw them on"
    assert_text "They will not change"
    assert_selector ".snapshot-tile b", text: "100%"
    assert_selector ".asked-line", text: "Why do my mornings climb?"
    assert_selector ".asked-line", text: "Should I change my ratios?"
  end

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

    fill_in "agreed_text", with: "Half-written note"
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

  # A filed visit and a made report are deleted the same way: the ✕ arms, the
  # row asks at its right end in place of its detail line, and the second click
  # does it. The twin of this assertion is in BuildingReportsTest.
  test "a filed visit is deleted in two clicks, the way a report is" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Filed."
    click_on "Archive"

    find(".archive-row__remove").click

    assert_selector ".archive-row.is-armed .archive-row__ask", text: "Really delete?"
    assert_no_selector ".archive-row.is-armed .archive-row__tir", visible: true
    find(".archive-row.is-armed .archive-row__remove").click

    assert_no_selector ".archive-row"
    assert_equal 0, Appointment.count
  end

  test "the agreed note on a filed visit saves itself" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Initial note."
    click_on "Archive"
    find(".archive-row__open").click

    fill_in "appointment[agreed_text]", with: "Revised after thinking about it."

    assert_text "Saved."
    assert_equal "Revised after thinking about it.", Appointment.sole.reload.agreed_text
  end

  test "asking again from last time puts the question back on the list" do
    visit appointment_desk_path
    within(".questions__add") { fill_in "question[text]", with: "Carry me over" }
    click_on "Add"
    fill_in "agreed_text", with: "Filed."
    click_on "Archive"

    within(".ask-again") { click_on "Ask again" }

    assert_selector ".ask-row__text", text: "Carry me over"
    assert_selector ".ask-again__on", text: "On my list"
  end

  test "a filed visit is deleted only on the second click" do
    visit appointment_desk_path
    fill_in "agreed_text", with: "Filed."
    click_on "Archive"

    find(".archive-row__remove").click
    assert_text "Really delete?"
    assert_equal 1, Appointment.count

    find(".archive-row.is-armed .archive-row__remove").click

    assert_text "That visit is gone."
    assert_equal 0, Appointment.count
  end

  test "archiving with nothing to file says so" do
    visit appointment_desk_path

    click_on "Archive"

    assert_text "Write down what they said, or add a question first."
    assert_equal 0, Appointment.count
  end
  # A 49px field beside a 33px button looked like a mistake; the design pads
  # them to the same height.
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
end
