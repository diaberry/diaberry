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

  # The pages a link opens were a sketch of the design: one 420 card, the
  # headline at 20px, and the credentials in the Nightscout card's 74px-label
  # grid, which ellipsised the address (user report: "those ugly screens"). The card
  # is the design's 560 now, and a field shows all of what it holds.
  test "the card is the design's, and the credentials are not clipped" do
    visit "/i/#{@token}"

    card = find(".link-card")
    assert_in_delta 560, card.rect.width, 1
    assert_equal "40px", page.evaluate_script(
      "getComputedStyle(document.querySelector('.link-card')).paddingLeft")
    # The headline is the page, so it is bigger than the sentence under it.
    assert_operator font_size(".link-page__title").to_f, :>, font_size(".invite__body").to_f

    click_on "Show me what to do"

    assert_equal 0, page.evaluate_script(<<~JS)
      (() => Array.from(document.querySelectorAll(".link-field__value"))
        .reduce((worst, e) => Math.max(worst, e.scrollWidth - e.clientWidth), 0))()
    JS
    assert_text @share.display_address
  end

  # The app names are links in a hairline list. They were tint pills, which is
  # the shape this app uses for a thing you press, not for a list of names.
  test "the app recommendations are a list, not pills" do
    visit "/i/#{@token}"
    click_on "Show me what to do"

    assert_equal 3, all(".link-app").length
    assert_equal "rgba(0, 0, 0, 0)", page.evaluate_script(
      "getComputedStyle(document.querySelector('.link-app')).backgroundColor")
    assert_equal "underline", page.evaluate_script(
      "getComputedStyle(document.querySelector('.link-app__name')).textDecorationLine")
  end

  # Worth knowing is a card of its own with a dot against each line. Folded into
  # the card above it under a hairline, its four notes read as conditions on the
  # sentence that had just said the setup worked.
  test "Worth knowing is its own card" do
    visit "/i/#{@token}"
    click_on "Show me what to do"
    grant_clipboard

    all(".link-field").each { it.find("button").click }

    assert_selector "h1", text: "That's it."
    assert_equal 2, all(".link-card", visible: true).length
    assert_selector ".link-card--knowing .link-knowing__head", text: "Worth knowing"
    assert_equal 4, all(".link-card--knowing .link-knowing__item").length
  end

  def font_size(selector)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json})).fontSize")
  end
end
