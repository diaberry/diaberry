require "application_system_test_case"

# What a phone meets at the address of a Diaberry nobody has set up yet
# (SPEC §8.1): one page asking it to use a computer, that fits the screen it is
# on. The server decides by the browser's own user agent, so the test hands the
# browser an iPhone's — and takes it back afterwards, because every system test
# in the run shares the one Chrome.
class SettingUpOnAPhoneTest < ApplicationSystemTestCase
  setup { @real_agent = page.evaluate_script("navigator.userAgent") }

  teardown { use_agent(@real_agent) if @real_agent }

  def use_agent(agent)
    page.driver.browser.execute_cdp("Emulation.setUserAgentOverride", userAgent: agent)
  end

  test "a phone is asked to use a computer, and the page fits its screen" do
    use_agent(IPHONE_AGENT)
    resize_to PHONE

    visit onboarding_path

    assert_selector "h1", text: "The first setup is best on a computer."
    assert_text "Once you're done, Diaberry shows you how to put it on your phone."
    assert_no_text "Type 1 Diabetes."
    assert_no_button "Set up Diaberry"

    sideways = page.evaluate_script(
      "document.documentElement.scrollWidth - document.documentElement.clientWidth"
    )
    assert_operator sideways, :<=, 0, "the page scrolls sideways on a phone"
  end

  test "the same address on a computer is the wizard" do
    resize_to DESKTOP

    visit onboarding_path

    assert_text "Type 1 Diabetes."
    assert_no_selector "h1", text: "The first setup is best on a computer."
  end
end
