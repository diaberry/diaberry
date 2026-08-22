require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # The design's two real behaviour switches sit at 700px and 860px, so the
  # default window is a desktop and phone tests resize explicitly (SPEC §7.2).
  DESKTOP = [ 1440, 1000 ].freeze
  TABLET  = [ 768, 1000 ].freeze
  PHONE   = [ 390, 844 ].freeze

  # WebAuthn binds credentials to an origin, and an RP ID has to be a domain
  # name — so the test server answers on localhost at a fixed port.
  Capybara.server_host = "localhost"
  Capybara.server_port = 43_117
  Capybara.app_host = "http://localhost:#{Capybara.server_port}"

  # One process, because the port above is fixed. Parallel workers would all
  # try to bind it, and the ones that failed would talk to another worker's
  # server — which is another worker's database.
  parallelize(workers: 1)

  driven_by :selenium, using: :headless_chrome, screen_size: DESKTOP do |options|
    options.add_argument("--force-device-scale-factor=1")
    options.add_argument("--hide-scrollbars")
  end

  setup do
    WebAuthn.configuration.allowed_origins = [ Capybara.app_host ]
    # The browser is shared across tests, so a test that resized to a phone
    # would otherwise hand the next one a 390px window.
    resize_to DESKTOP
  end

  # Chrome's virtual authenticator: a real WebAuthn ceremony with no hardware.
  def with_virtual_authenticator
    authenticator = page.driver.browser.add_virtual_authenticator(
      ::Selenium::WebDriver::VirtualAuthenticatorOptions.new(
        protocol: :ctap2,
        transport: :internal,
        resident_key: true,
        user_verification: true,
        user_verified: true
      )
    )
    yield authenticator
  ensure
    authenticator&.remove!
  end

  # The recovery link is the only sign-in that needs no authenticator. Minted
  # the way the server mints it, so these tests walk the real single-use path
  # instead of a hand-rolled token beside it (SPEC §6.1).
  def sign_in_through_recovery(user = @user)
    visit "/recovery/#{Recovery.mint(user)}"
  end

  def forget_this_browser
    page.driver.browser.manage.delete_all_cookies
  end

  # Chrome will not make a window narrower than about 500px on macOS, so
  # resizing alone quietly ran every phone test at 500 there while CI got the
  # real 390 — which is how a picker that opened off the left of the screen
  # stayed hidden until it reached Linux. Below that floor the viewport is set
  # directly instead, so the sizes above mean the same thing everywhere.
  #
  # The override is cleared again at any width Chrome can honour on its own,
  # because it outranks a plain window resize: left in place, it would silently
  # pin the viewport for every later resize in the same test.
  # mobile: false on purpose — this is about width, not touch emulation.
  CHROME_MIN_WINDOW_WIDTH = 500

  def resize_to(size)
    width, height = size
    page.driver.browser.manage.window.resize_to(width, height)

    if width < CHROME_MIN_WINDOW_WIDTH
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
        width: width, height: height, deviceScaleFactor: 1, mobile: false)
    else
      page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
  end

  # Walks the wizard the way a person would.
  def onboard_in_browser(name: "Mia Molvik", nightscout: nil)
    visit onboarding_path
    click_on "Set up Diaberry"

    # the intro plays for a few seconds and then moves on by itself
    assert_selector "a", text: "Skip"
    click_on "Skip"

    assert_selector "h1", text: "What is your name?"
    fill_in "onboarding[name]", with: name
    click_on "Continue"

    assert_selector "h1", text: "Make Diaberry yours."
    click_on "Skip for now"

    # A date of birth is required now: every report carries one.
    assert_selector "h1", text: "When were you born?"
    fill_in "onboarding[dob_day]", with: "14"
    fill_in "onboarding[dob_month]", with: "3"
    fill_in "onboarding[dob_year]", with: "2001"
    click_on "Continue"

    assert_selector "h1", text: "Which diabetes type you have?"
    find("button.choice", text: "Type 1").click
    assert_selector "button.choice[aria-pressed=true]", text: "Type 1"
    # The year is asked for too, and Continue waits for it.
    select "2025", from: "onboarding[diagnosis_year]"
    click_on "Continue"

    assert_selector "h1", text: "How do you read your glucose?"
    find("button.choice", text: "mmol/L").click
    assert_selector "button.choice[aria-pressed=true]", text: "mmol/L"
    click_on "Continue"

    assert_selector "h1", text: "What is your range?"
    click_on "Continue"

    assert_selector "h1", text: "Where are your readings?"
    if nightscout
      fill_in "onboarding[nightscout_url]", with: nightscout
      click_on "Continue"
    else
      visit onboarding_path(step: "done")
    end

    assert_selector "h1", text: "All done."
    click_on "Create account with a passkey"
  end
end
