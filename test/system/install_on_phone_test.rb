require "application_system_test_case"

# Both surfaces, on an account no phone has signed into — which is what keeps
# the prompt alive (SPEC §7.5).
class InstallOnPhoneTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    sign_in_through_recovery
  end

  test "the banner floats bottom-left and opens the QR" do
    visit diary_path

    assert_selector ".install-banner", text: "Add Diaberry to your phone"

    corner = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector('.install-banner').getBoundingClientRect()
        return { left: box.left, fromBottom: window.innerHeight - box.bottom }
      })()
    JS

    assert_in_delta 24, corner["left"], 2, "the banner belongs in the left corner"
    assert_operator corner["fromBottom"], :<=, 32, "and in the bottom one"
    assert_operator corner["fromBottom"], :>=, 8

    click_on "Show me how"

    assert_selector ".install-dialog", visible: true
    assert_selector ".install-qr", visible: true
    assert_text "Scan with your phone's camera"
  end

  test "the platform tabs swap the instructions with no JavaScript" do
    visit diary_path
    click_on "Show me how"

    assert_selector ".install-steps[data-platform='ios']", visible: true
    assert_no_selector ".install-steps[data-platform='android']", visible: true
    assert_text "Tap the Share icon in Safari's toolbar"

    find(".install-platform__tabs label", text: "Android").click

    assert_selector ".install-steps[data-platform='android']", visible: true
    assert_no_selector ".install-steps[data-platform='ios']", visible: true
    assert_text "Tap the ⋮ menu in Chrome's toolbar"

    # And no ring around the pair for having tapped it: a radio matches
    # `:focus-visible` on a click as well as on a tab, so the rule that drew one
    # drew it for everybody (SPEC §7.5).
    assert_equal "none", page.evaluate_script(
      "getComputedStyle(document.querySelector('.install-platform__tabs')).outlineStyle")
  end

  test "Done closes it and the banner is still there" do
    visit diary_path
    click_on "Show me how"
    assert_selector ".install-dialog", visible: true

    click_on "Done"

    assert_no_selector ".install-dialog", visible: true
    assert_selector ".install-banner"
  end

  test "the X sends it away and it does not come back today" do
    visit diary_path
    find(".install-banner__close").click

    assert_no_selector ".install-banner"

    visit patterns_path
    assert_no_selector ".install-banner"
  end

  # "Add this to your phone" makes no sense read on the phone — neither surface
  # shows there. The section used to, because only the banner had the rule.
  test "neither surface shows on a phone" do
    resize_to PHONE

    visit diary_path
    assert_no_selector ".install-banner", visible: true

    visit profile_path
    assert_no_selector ".install-section", visible: true
  end

  test "the profile carries a section with no way to dismiss it" do
    visit profile_path

    assert_selector ".install-section", text: "Add Diaberry to your phone"
    assert_no_selector ".install-banner", visible: true
    assert_no_selector ".install-section .install-banner__close"

    click_on "Show me how"
    assert_selector ".install-qr", visible: true
  end

  # A phone having signed in is the kill switch: the app is on a phone, which
  # is the only thing either surface was asking for.
  test "a phone signing in ends both of them" do
    already_on_a_phone

    visit diary_path
    assert_no_selector ".install-banner", visible: :all

    visit profile_path
    assert_no_selector ".install-section", visible: :all
  end

  # And a second passkey does not, however much it looks like one: a synced
  # keychain signs a phone in without ever creating one (SPEC §7.5).
  test "a second passkey leaves both of them alone" do
    add_a_passkey(@user, "Laptop")
    add_a_passkey(@user, "Phone")

    visit diary_path
    assert_selector ".install-banner", visible: true

    visit profile_path
    assert_selector ".install-section", visible: true
  end
end
