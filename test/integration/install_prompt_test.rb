require "test_helper"

# Both surfaces of "add Diaberry to your phone", and everything that hides
# them (SPEC §7.5).
class InstallPromptTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  # ---- the banner ---------------------------------------------------------

  test "it floats over the data screens, with a QR behind Show me how" do
    get diary_path

    assert_select ".install-banner"
    assert_select ".install-banner__title", text: "Add Diaberry to your phone"
    assert_select ".install-banner__note", text: /One scan/
    assert_select ".install-banner .install-prompt__cta", text: "Show me how"
    assert_select ".install-banner .install-qr path[d]"
  end

  test "the QR encodes this server's own address and nothing else" do
    get diary_path

    label = css_select(".install-banner .install-qr").first["aria-label"]

    assert_equal "A QR code for http://www.example.com", label
  end

  test "the profile carries the section instead, and no banner" do
    get profile_path

    assert_select ".install-section__title", text: "Add Diaberry to your phone"
    assert_select ".install-banner", count: 0
    assert_select ".install-prompt .install-qr path[d]"
  end

  # ---- the cadence --------------------------------------------------------

  test "the first X buys a week, the second a fortnight, the third silence" do
    dismiss!
    assert_no_banner
    travel 6.days
    assert_no_banner
    travel 2.days
    assert_banner "back after a week"

    dismiss!
    travel 13.days
    assert_no_banner
    travel 2.days
    assert_banner "back after a fortnight"

    dismiss!
    travel 10.years
    assert_no_banner "the third X is permanent"
  end

  test "the X sends you back where you were" do
    get patterns_path
    delete install_banner_path, headers: { "HTTP_REFERER" => patterns_url }

    assert_redirected_to patterns_url
  end

  # The whole point of the settings section: the banner can be gone for good
  # and the way onto a phone is still there.
  test "the section survives the third X" do
    3.times { dismiss! }

    get diary_path
    assert_select ".install-banner", count: 0

    get profile_path
    assert_select ".install-section__title", text: "Add Diaberry to your phone"
  end

  # The banner is drawn by the layout, so it rides on pages that answer with an
  # ETag. If dismissing it left the etag alone, the browser would revalidate,
  # be told 304, and paint the copy that still had the banner in it.
  test "dismissing it changes the etag of every screen it was on" do
    before = %i[diary patterns].index_with do |screen|
      get(screen == :diary ? diary_path : patterns_path)
      response.headers["ETag"]
    end

    delete install_banner_path

    before.each do |screen, etag|
      get(screen == :diary ? diary_path : patterns_path)
      refute_equal etag, response.headers["ETag"], "#{screen} would answer 304 with the banner"
    end
  end

  test "a phone signing in changes it too" do
    get diary_path
    etag = response.headers["ETag"]

    phone_signs_in!
    get diary_path

    refute_equal etag, response.headers["ETag"]
  end

  # ---- the kill switch ----------------------------------------------------

  test "a phone signing in ends both surfaces" do
    phone_signs_in!

    get diary_path
    assert_select ".install-banner", count: 0

    get profile_path
    assert_select ".install-section", count: 0
  end

  test "the devices list always offers the QR for the next phone" do
    get profile_path
    assert_select ".install-section"
    assert_select "button", text: "Add another phone"
    assert_select ".install-qr path[d]", count: 2
    assert_select ".install-platform input[type=radio]", count: 4
    assert_select "input#install-ios"
    assert_select "input#devices-install-ios"

    phone_signs_in!

    get profile_path
    assert_select ".install-section", count: 0
    assert_select "button", text: "Add another phone"
    assert_select ".install-qr path[d]", count: 1
  end

  test "a phone beats a cookie that would have shown it" do
    get diary_path
    assert_select ".install-banner"

    phone_signs_in!

    get diary_path
    assert_select ".install-banner", count: 0
  end

  # The question that moved this off passkeys (user report: "what if you have iphone
  # with the same passkey (cause you use icloud keychain)?"). Signing in with a
  # passkey iCloud already holds stamps `last_used_at` and creates nothing, so
  # counting passkeys left the prompt up for ever for most Apple users.
  test "a second passkey is not a phone, and a synced one is not even that" do
    second_passkey!

    get diary_path
    assert_select ".install-banner"

    get profile_path
    assert_select ".install-section__title", text: "Add Diaberry to your phone"
  end

  # And a laptop is not a phone either, however many times it signs in.
  test "another desktop sign-in is not a phone" do
    open_session { |other| sign_in_with_passkey(on: other) }

    assert_operator @user.devices.count, :>, 1
    get diary_path

    assert_select ".install-banner"
  end

  # ---- the instructions ---------------------------------------------------

  test "both platforms are on the page, and CSS decides which is showing" do
    get diary_path

    assert_select ".install-steps[data-platform='ios'] li", 3
    assert_select ".install-steps[data-platform='android'] li", 3
    assert_select ".install-steps[data-platform='ios'] li", text: /Add to Home Screen/
    assert_select ".install-steps[data-platform='android'] li", text: /⋮ menu in Chrome/
    assert_select "#install-ios[checked]"
  end

  private

  def dismiss!
    delete install_banner_path
    follow_redirect!
  end

  def assert_banner(message = nil)
    get diary_path
    assert_select ".install-banner", { count: 1 }, message
  end

  def assert_no_banner(message = nil)
    get diary_path
    assert_select ".install-banner", { count: 0 }, message
  end

  # Through `Device.open!`, so `DeviceName` reads the agent the way a real
  # sign-in would rather than the row being named by hand.
  def phone_signs_in!
    Device.open!(user: @user, request: ActionDispatch::Request.new(
      "HTTP_USER_AGENT" => "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) " \
                           "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 " \
                           "Mobile/15E148 Safari/604.1",
      "REMOTE_ADDR" => "127.0.0.1"
    ))
    assert_equal [ "iPhone" ], @user.devices.pocket.pluck(:name)
  end

  def second_passkey!
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(
          user: { id: "x", name: "x" }
        ).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: credential.sign_count, nickname: "Phone")
  end
end
