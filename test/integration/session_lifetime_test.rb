require "test_helper"

# What one sign-in is worth, and where that is decided. The cookie carries a
# device token and an expiry; the Device row is what actually gates a request
# (SPEC §6.1).
class SessionLifetimeTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey
    Current.user = @user
  end

  # The bug this table was built on top of: Rails' default writes the session
  # cookie with no Expires at all, which makes it a browser-session cookie —
  # discarded when the window closes, and on iOS every time the system evicts a
  # home-screen web app. Thirty days of server-side session were unreachable
  # because the proof was thrown away first.
  test "the session cookie is given a lifetime, not left to the browsing session" do
    sign_in_with_passkey

    header = Array(response.headers["Set-Cookie"]).join("\n")
                  .lines.find { it.start_with?("_diaberry_session=") }

    assert header.present?, "signing in should set the session cookie"
    assert_match(/expires=/i, header, "the session cookie must not be a browser-session cookie")

    expires = Time.parse(header[/expires=([^;]+)/i, 1])
    assert_in_delta Diaberry::SESSION_MAX_AGE.from_now, expires, 1.hour
  end

  # The agents below are iPhones on iOS 26: `allow_browser versions: :modern`
  # answers 406 to Safari older than 17.2, so a stale fixture tests the guard
  # rather than the session.
  IPHONE_SAFARI = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) " \
                  "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1".freeze
  # The same phone with Diaberry on its home screen: no Safari, no Version.
  IPHONE_APP = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) " \
               "AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148".freeze

  test "signing in opens one device, named and attributed to the passkey" do
    assert_difference -> { Device.count }, 1 do
      sign_in_with_passkey(headers: { "HTTP_USER_AGENT" => IPHONE_SAFARI })
    end

    device = Device.sole
    assert_equal @user, device.user
    assert_equal @user.passkeys.sole, device.passkey
    assert_equal "iPhone", device.name
    assert_equal "Safari", device.browser
    assert device.authenticated_at.present?
    assert device.last_seen_at.present?
  end

  # The home-screen app and the browser on the same phone are two sessions, and
  # the user agent is the only thing that tells them apart.
  test "an iOS home screen app is named as one" do
    sign_in_with_passkey(headers: { "HTTP_USER_AGENT" => IPHONE_APP })

    assert_equal "Home screen app", Device.sole.browser
  end

  # Two gates, one duration. This is the cookie's: past its expiry the browser
  # stops sending it at all, so the row is never even presented.
  test "past thirty days the browser stops presenting the cookie" do
    sign_in_with_passkey
    get diary_path
    assert_response :success

    travel Diaberry::SESSION_MAX_AGE + 1.day do
      get diary_path
      assert_redirected_to new_session_path
    end
  end

  # And this is the row's, which is the one that matters: a cookie copied out of
  # a browser and replayed by something that ignores expiry gets nowhere, and
  # the row it names is deleted on the spot.
  test "a device past thirty days is refused even with the cookie in hand" do
    sign_in_with_passkey
    Device.sole.update_column(:authenticated_at, (Diaberry::SESSION_MAX_AGE + 1.day).ago)

    get diary_path

    assert_redirected_to new_session_path
    assert_equal 0, Device.count, "an expired device should not linger in the list"
  end

  test "the ceiling is not reached a day early" do
    sign_in_with_passkey

    travel Diaberry::SESSION_MAX_AGE - 1.day do
      get diary_path
      assert_response :success
    end
  end

  # A write per request would be a write per page view.
  test "last seen moves with use, but not on every request" do
    sign_in_with_passkey
    device = Device.sole
    first_seen = device.last_seen_at

    get diary_path
    assert_equal first_seen.to_i, device.reload.last_seen_at.to_i

    travel Device::SEEN_EVERY + 1.minute do
      get diary_path
      assert_operator device.reload.last_seen_at, :>, first_seen
    end
  end

  test "logging out closes its own device and no other" do
    sign_in_with_passkey
    other = open_session
    sign_in_with_passkey(on: other)
    assert_equal 2, Device.count

    delete session_path

    assert_redirected_to new_session_path
    assert_equal 1, Device.count

    other.get diary_path
    assert_equal 200, other.response.status, "the other device should be untouched"
  end

  # The one way in that uses no passkey at all.
  test "a recovery link opens a device with no passkey named" do
    get "/recovery/#{Recovery.mint(@user)}"

    assert_redirected_to profile_path
    assert_nil Device.sole.passkey
  end

  test "a cookie whose device is gone is simply not signed in" do
    sign_in_with_passkey
    Device.sole.destroy

    get diary_path

    assert_redirected_to new_session_path
  end

  test "the cleanup job clears devices nobody will open again" do
    sign_in_with_passkey
    Device.sole.update_column(:authenticated_at, Diaberry::SESSION_MAX_AGE.ago - 1.day)

    CleanupJob.perform_now

    assert_equal 0, Device.count
  end
end
