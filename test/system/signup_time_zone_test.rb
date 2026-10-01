require "application_system_test_case"

# The time zone line on the units and clock screen (SPEC §8.1), in a browser:
# the zone comes from the device, Change opens the city search, and the pick
# is on the line when the screen is answered.
class SignupTimeZoneTest < ApplicationSystemTestCase
  teardown { page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: "") }

  test "the line shows the device's zone, and Change picks another" do
    page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: "Europe/Oslo")
    walk_to_units

    assert_selector ".onboard-zone__line", text: "Your time zone: Oslo · Change"
    take_screenshot if ENV["SHOTS"]

    within(".onboard-zone__line") { click_on "Change" }
    find(".tz-search__input").fill_in with: "berg"
    find(".tz-place", text: "Bergen").click
    assert_selector ".onboard-zone__line b", text: "Bergen"
    take_screenshot if ENV["SHOTS"]

    click_on "Continue"
    assert_selector "h1", text: "What is your range?"
  end

  private

  # The wizard's own path to the units screen, as `onboard_in_browser` walks
  # it: the name step is what posts the device's zone.
  def walk_to_units
    visit onboarding_path
    click_on "Set up Diaberry"
    click_on "Skip"
    find(".choice", text: "A looping app runs my insulin").click
    # Wait for the next screen before pressing on it: the two choice screens put
    # their cards in the same place, and a press that arrives while the first is
    # still being swapped out lands on the first again (see `settle_motion`).
    assert_selector "h1", text: "Which AID app do you use right now?"
    settle_motion
    find(".choice", text: "Trio").click
    assert_selector "h1", text: "Connect Trio."
    click_on "Continue"
    find(".choice", text: "No, this is my first time").click
    assert_selector ".onboard__infobox-title", text: "Then we start from today."
    click_on "Continue"
    fill_in "onboarding[name]", with: "Mia"
    click_on "Continue"
    click_on "Skip for now"
    fill_in "onboarding[dob_day]", with: "14"
    fill_in "onboarding[dob_month]", with: "3"
    fill_in "onboarding[dob_year]", with: "2001"
    click_on "Continue"
    assert_selector "h1", text: "When were you diagnosed?"
    click_on "Continue"
    assert_selector "h1", text: "How do you read your sugar?"
  end
end
