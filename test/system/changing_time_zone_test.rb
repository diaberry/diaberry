require "application_system_test_case"

# Telling Diaberry about a trip, from Profile (SPEC §8.8): the window grows as
# it is answered, and saving files the days in the trip's zone.
class ChangingTimeZoneTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "Europe/Oslo")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
  end

  test "a trip: search, travelling, dates, a time, save, change the dates, remove it" do
    # The back-home calendar greys the days before the arrival, and opens on
    # this month: on the 1st or 2nd there is nothing before "yesterday" to grey.
    travel_to Time.utc(2026, 9, 16, 12)
    visit profile_path
    within(".time-zone") { assert_text "Your time zone" }
    click_on "Change time zone"

    within ".tz-window" do
      assert_selector ".dialog__head span", text: "Change time zone"
      find(".tz-search__input").fill_in with: "toky"
      assert_selector ".tz-place", text: "Tokyo"
      take_screenshot if ENV["SHOTS"]
      find(".tz-place", text: "Tokyo", match: :first).click

      assert_selector ".tz-city__name", text: "Tokyo"
      assert_text "+7 h from Oslo"
      find(".tz-kind", text: "I’m travelling").click
      assert_text "When did you arrive?"

      # Each choice re-renders the window's frame; wait for it before the next.
      first(".tz-q", text: "When did you arrive?").click_on "Yesterday"
      assert_selector "#tz-at"
      find(".tz-q", text: "When are you back home?").click_on "Pick a date"
      within(".tz-calendar") { assert_selector ".tz-calendar__day--off" }
      tomorrow = Current.today + 1
      within(".tz-calendar") do
        find("a.month-step[aria-label='Later month']").click if tomorrow.month != Current.today.month
        assert_text tomorrow.strftime("%B %Y")
        click_on tomorrow.day.to_s, exact: true
      end
      assert_no_selector ".tz-calendar"
      assert_selector "#tz-bt"
      find("#tz-at").select "3:00 pm"
      assert_selector "#tz-at option[selected]", text: "3:00 pm"
      assert_selector ".tz-window__summary", text: "Diaberry will show your glucose, insulin and carbs in Tokyo time"
      take_screenshot if ENV["SHOTS"]
      click_on "Save"
    end

    assert_no_selector ".tz-window"
    trip = ZonePeriod.trips.sole
    assert_equal 900, trip.start_minute
    within ".time-zone" do
      assert_text "Active"
      assert_text "Tokyo ·"
      assert_text "back in Oslo time on"
      assert_text "Home ·"
      if ENV["SHOTS"]
        execute_script("document.querySelector('.time-zone').scrollIntoView()")
        take_screenshot
      end

      click_on "Change dates"
    end
    within(".tz-window") { assert_selector ".dialog__head span", text: "Tokyo · change dates" }
    find(".tz-window .dialog__close").click
    assert_no_selector ".tz-window"

    within(".time-zone") { find(".tz-remove").click }
    within(".tz-confirm") do
      assert_text "Remove this trip? Those days go back to Oslo time."
      click_on "Remove"
    end
    within(".time-zone") { assert_no_text "Active" }
    assert_empty ZonePeriod.trips
  ensure
    travel_back
  end

  test "nothing by that name" do
    visit profile_path(tz: { mode: "new" })
    find(".tz-search__input").fill_in with: "qqqzz"
    assert_text "Nothing by that name. Try the nearest big city, or your country."
    find(".tz-search__input").fill_in with: "norw"
    assert_selector ".tz-place", text: "Norway"
    assert_selector ".tz-place__sub", text: "Oslo time"
  end
end
