require "application_system_test_case"

# One green button at a time (SPEC §8.10).
class InvitePageTest < ApplicationSystemTestCase
  setup do
    @user = create_user(name: "Mia Molvik", timezone: "UTC")
    Current.user = @user
    @user.update!(source_mode: "default")
    @share, = Share.mint!(name: "Mum", kind: "person")
    @token = @share.invite.token
  end

  test "one green button at a time, and copying the password finishes" do
    visit "/i/#{@token}"

    assert_selector "h1", text: "Mia Molvik asked you to look out for them."
    click_on "Show me what to do"

    assert_selector "h1", text: "Two things and you're done."
    grant_clipboard

    address, password = all(".link-field")
    assert_includes address.find("button")[:class], "pill--primary"
    assert password.find("button").disabled?, "the password waits its turn"

    address.find("button").click

    assert_no_selector ".link-page__done", visible: true
    assert_not_includes address.find("button")[:class], "pill--primary"
    assert_includes password.find("button")[:class], "pill--primary"
    assert_not password.find("button").disabled?

    password.find("button").click

    assert_selector "h1", text: "That's it. You're looking out for Mia."
    assert_text "The alarms come from your app, not from us."
    assert_no_selector ".link-field", visible: true
  end


  # The same sequence runs on the pages that set up your own devices.
  test "the setup page walks the same two steps" do
    UploadCredential.mint!(claimed: true)
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p",
                                    app_label: "Trio")

    visit "/s/#{token}"

    assert_selector "h1", text: "Connect Trio to Diaberry."
    click_on "Show me what to do"

    assert_selector "h1", text: "Two things and you're done."
    grant_clipboard

    address, password = all(".link-field")
    assert password.find("button").disabled?

    address.find("button").click
    assert_not password.find("button").disabled?

    password.find("button").click

    assert_selector "h1", text: "That is everything Trio needs."
    assert_text "Nothing Diaberry does can reach your pump."
  end

  private

  def grant_clipboard
    page.driver.browser.execute_cdp("Browser.grantPermissions",
                                    origin: page.server_url,
                                    permissions: [ "clipboardReadWrite", "clipboardSanitizedWrite" ])
  end
end
