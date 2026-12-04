require "application_system_test_case"

# The onboarding tour's popup, as a new account meets it (SPEC §8.13). What the
# tour does once it starts is not here yet; this is the card, the two ways out of
# it, and the way back.
class BeingOfferedTheTourTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC", setup_finished_at: Time.current)
    Current.user = @user
    sign_in_through_recovery(tour: :pending)
  end

  test "a new account is offered the tour bottom-right, and the app is still theirs while it sits there" do
    visit diary_path

    within ".tour-card" do
      assert_text "Welcome to Diaberry, Mia."
      assert_text "Want a quick tour of how everything works?"
      assert_button "Let’s start"
      assert_button "I already know how it works"
    end

    settle_motion # the card rises into place
    corner = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector('.tour-card').getBoundingClientRect()
        return { fromRight: window.innerWidth - box.right, fromBottom: window.innerHeight - box.bottom }
      })()
    JS
    assert_in_delta 24, corner["fromRight"], 2, "the card belongs in the right corner"
    assert_in_delta 24, corner["fromBottom"], 2, "and the bottom one"

    # Nothing is locked: the tabs work, and the card is still there afterwards.
    click_on "Patterns"
    assert_current_path(/patterns/)
    assert_selector ".tour-card", visible: true
    click_on "Diary"
    assert_current_path(/diary/)
    assert_selector ".tour-card", text: "Welcome to Diaberry, Mia."
  end

  test "the install banner and the time zone card wait for it" do
    visit diary_path

    assert_selector ".tour-card", visible: true
    assert_no_selector ".install-banner", visible: true
  end

  test "a refresh brings it back, because nothing about it was answered" do
    visit diary_path
    page.refresh

    assert_selector ".tour-card", text: "Welcome to Diaberry, Mia."
    assert_nil @user.reload.tour_finished_at
  end

  test "I already know how it works ends it for good, says where it lives, and lets the banner back" do
    visit diary_path
    click_on "I already know how it works"

    assert_text "The tour will be waiting in Profile whenever you want it."
    assert_no_selector ".tour-card", visible: true
    assert_not_nil @user.reload.tour_finished_at

    # The line takes itself away.
    assert_no_text "The tour will be waiting in Profile", wait: 8

    # One corner card at a time: this browser is on another clock than UTC, so
    # the time zone card takes the first turn and the banner waits behind it.
    # Either is "the corner is theirs again".
    visit patterns_path
    assert_no_selector ".tour-card", visible: true
    assert_selector ".install-banner", visible: true

    page.refresh
    assert_no_selector ".tour-card", visible: true
  end

  test "Profile brings the card back, and answering it again changes nothing" do
    visit diary_path
    click_on "I already know how it works"
    assert_no_selector ".tour-card", visible: true
    assert_not_nil (first = @user.reload.tour_finished_at)

    visit profile_path
    assert_no_selector ".tour-card", visible: true
    click_on "Restart the tour"

    assert_selector ".tour-card", visible: true, text: "Welcome to Diaberry, Mia."
    assert_equal "Let’s start", page.evaluate_script("document.activeElement.textContent.trim()"),
                 "the keyboard lands on the card's first button"

    click_on "I already know how it works"
    assert_no_selector ".tour-card", visible: true
    assert_equal first, @user.reload.tour_finished_at

    # The row is still there for the next time, with the card gone again.
    click_on "Restart the tour"
    assert_selector ".tour-card", visible: true
  end

  test "a narrow window sees none of it, and the tour waits for a wider one" do
    resize_to [ 800, 900 ]
    visit diary_path

    assert_no_selector ".tour-card", visible: true
    assert_nil @user.reload.tour_finished_at, "not seen is not answered"

    visit profile_path
    assert_no_selector ".tour-restart", visible: true

    resize_to DESKTOP
    visit diary_path
    assert_selector ".tour-card", visible: true
  end
end
