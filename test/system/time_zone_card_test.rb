require "application_system_test_case"

# "Your device is on New York time." (SPEC §7.6). The browser decides, from
# its own clock, so these tests move Chrome's time zone rather than stubbing
# anything: the card has to find the difference itself.
class TimeZoneCardTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "Europe/Oslo", setup_finished_at: Time.current)
    Current.user = @user
    sign_in_through_recovery
  end

  # The browser is shared between tests, so its clock goes back.
  teardown { device_zone("") }

  test "on another clock the card asks, in the banner's corner, and Not now sticks" do
    device_zone("America/New_York")
    visit root_path

    within ".tz-card" do
      assert_text "Your device is on New York time."
      assert_text "Travelling? Tell Diaberry, so your days line up with New York clocks."
    end
    assert_no_selector ".install-banner:not(.tz-card)", visible: true
    take_screenshot if ENV["SHOTS"]

    click_on "Not now"
    assert_no_selector ".tz-card", visible: true
    assert_selector ".install-banner", visible: true, text: "Add Diaberry to your phone"

    visit root_path
    assert_selector ".tz-card", visible: :hidden
    assert_no_selector ".tz-card", visible: true
  end

  test "Change time zone opens the window with that city chosen" do
    device_zone("America/New_York")
    visit root_path

    within(".tz-card") { click_on "Change time zone" }
    within ".tz-window" do
      assert_selector ".tz-city__name", text: "New York"
      assert_text "Are you travelling, or have you moved?"
    end
  end

  # Oslo and Berlin are one clock under two names: nothing to ask.
  test "the same clock under another name asks nothing" do
    device_zone("Europe/Berlin")
    visit root_path
    assert_selector ".tz-card", visible: :hidden
    assert_no_selector ".tz-card", visible: true
  end

  test "while a trip covers today there is no card" do
    ZonePeriod.create!(kind: "trip", zone: "America/New_York", city: "New York",
                       starts_at: 2.days.ago, ends_at: 3.days.from_now)
    device_zone("America/New_York")
    visit root_path
    assert_no_selector ".tz-card", visible: :all
  end

  private

  def device_zone(zone) = page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: zone)
end
