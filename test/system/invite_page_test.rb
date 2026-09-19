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

  # Taking the password is taking the last field on a long card, so it is taken
  # from the bottom of the screen — and the done panel is a sibling swapped in
  # rather than a page visited, so nothing moved the scroll back (user report: "i
  # usually look at the bottom part of the screen"). On a phone the berry and
  # the green tick were above the fold every time.
  #
  # A phone, because the desktop window the suite runs at is taller than the
  # done panel: the browser clamps the scroll to the top on its own there, and
  # the page looks fine for a reason that has nothing to do with the page.
  test "finishing the invite puts the top of the page back on screen" do
    resize_to PHONE
    visit "/i/#{@token}"
    click_on "Show me what to do"
    grant_clipboard

    scroll_to_bottom
    assert_operator scroll_y, :>, 0, "the steps card is short enough not to test this"

    take_both_credentials
    assert_selector "h1", text: "That's it."

    settle_motion
    assert_equal 0, scroll_y
    assert_equal "That's it. You're looking out for Mia.", focused_text
  end

  test "finishing the setup page puts the top of the page back on screen" do
    UploadCredential.mint!(claimed: true)
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p",
                                    app_label: "Trio")

    resize_to PHONE
    visit "/s/#{token}"
    click_on "Show me what to do"
    grant_clipboard

    scroll_to_bottom
    assert_operator scroll_y, :>, 0, "the steps card is short enough not to test this"

    take_both_credentials
    assert_selector "h1", text: "That is everything Trio needs."

    settle_motion
    assert_equal 0, scroll_y
    assert_equal "That is everything Trio needs.", focused_text
  end

  private

  def scroll_to_bottom
    settle_motion
    page.execute_script("window.scrollTo(0, document.documentElement.scrollHeight)")
    settle_motion
  end

  def scroll_y
    page.evaluate_script("Math.round(window.scrollY)")
  end

  # The heading takes focus, so a keyboard and a screen reader arrive where the
  # page now is rather than on the button that has just been hidden.
  def focused_text
    page.evaluate_script("document.activeElement.textContent.trim()")
  end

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

    take_both_credentials

    assert_selector "h1", text: "That's it."
    assert_equal 2, all(".link-card", visible: true).length
    assert_selector ".link-card--knowing .link-knowing__head", text: "Worth knowing"
    assert_equal 4, all(".link-card--knowing .link-knowing__item").length
  end

  # The name circle was drawing as a tall narrow ellipse: `initials--36` is a
  # class no stylesheet defined, and `.initials` has no size of its own, so the
  # span took the shape of the letter inside it (user report: "this looks still
  # broken you see? the profile picture").
  test "the name circle on the invite page is a circle" do
    visit "/i/#{@token}"
    click_on "Show me what to do"

    avatar = find(".link-page__wholine .initials")
    assert_in_delta 36, avatar.rect.width, 0.5
    assert_in_delta avatar.rect.width, avatar.rect.height, 0.5, "an ellipse, not a circle"
  end

  # And the Done card had no gaps at all, for the same kind of reason: it asked
  # for `stack-5`, which nothing defined, so the tick sat against the headline
  # (user report: "the checkmark is too close to the text").
  test "the Done card stacks with the design's own gap" do
    visit "/i/#{@token}"
    click_on "Show me what to do"
    grant_clipboard

    take_both_credentials
    assert_selector "h1", text: "That's it."

    assert_equal 20, page.evaluate_script(<<~JS)
      (() => { const card = document.querySelector("[data-copy-sequence-target='done'] .link-card");
        const tick = card.querySelector(".link-tick").getBoundingClientRect();
        const title = card.querySelector(".link-page__title").getBoundingClientRect();
        return Math.round(title.top - tick.bottom); })()
    JS
  end

  # One green button at a time means the second one is disabled until the first
  # has been taken, so the two clicks cannot be sent together: collecting both
  # fields and clicking straight through hit a disabled button, which does
  # nothing at all, and left the page on step two. `--waiting` going is the
  # signal that the password has its turn, and Capybara waits for it.
  def take_both_credentials
    # The card arrives on `om-rise`, six pixels of travel over --dur-slow, and a
    # click sent while it is still moving lands where the button was rather than
    # where it is — so it does nothing, the sequence never advances, and the
    # password sits waiting for ever. It only showed in a full suite, where the
    # machine is busy enough to widen the window.
    assert_selector "h1", text: "Two things and you're done."
    settle_motion

    address, password = all(".link-field")

    address.find("button").click
    assert_no_selector ".link-field--waiting"

    password.find("button").click
  end

  def font_size(selector)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json})).fontSize")
  end
end
