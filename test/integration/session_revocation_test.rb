require "test_helper"

# Removing a passkey used to look like revoking access without revoking
# anything: an encrypted cookie cannot be cancelled one device at a time, so
# the device it belonged to stayed signed in for the rest of its thirty days
# (SPEC §6.1).
class SessionRevocationTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey
    Current.user = @user
  end

  def add_second_passkey
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Second device")
  end

  test "a session older than the revocation line is refused" do
    sign_in_with_passkey
    get diary_path
    assert_response :success

    # Somewhere else, a passkey is removed two minutes later.
    travel 2.minutes
    @user.update!(sessions_valid_from: Time.current)

    get diary_path

    assert_redirected_to new_session_path
  end

  test "removing a passkey draws the line" do
    add_second_passkey
    sign_in_with_passkey

    assert_nil @user.reload.sessions_valid_from

    delete passkey_path(@user.passkeys.first)

    assert_redirected_to profile_path
    assert @user.reload.sessions_valid_from.present?
    assert_match(/every other device is signed out/, flash[:notice])
  end

  # The device in your hand just proved itself; bouncing it would be theatre.
  test "the device that removed the passkey stays signed in" do
    add_second_passkey
    sign_in_with_passkey

    delete passkey_path(@user.passkeys.first)

    get diary_path
    assert_response :success
  end

  test "a refused attempt to remove the last passkey draws no line" do
    sign_in_with_passkey

    delete passkey_path(@user.passkeys.first)

    assert_nil @user.reload.sessions_valid_from
    assert_equal 1, @user.passkeys.count

    get diary_path
    assert_response :success
  end

  test "signing in again after a revocation works" do
    @user.update!(sessions_valid_from: Time.current)

    sign_in_with_passkey

    get diary_path
    assert_response :success
  end

  # The line is a floor, not an expiry: it must not quietly shorten the
  # thirty days a fresh sign-in is worth.
  test "the line does not expire a session minted after it" do
    @user.update!(sessions_valid_from: Time.current)
    sign_in_with_passkey

    travel 29.days do
      get diary_path
      assert_response :success
    end
  end

  test "the thirty day ceiling still applies on top of it" do
    sign_in_with_passkey

    travel Authentication::SESSION_MAX_AGE + 1.day do
      get diary_path
      assert_redirected_to new_session_path
    end
  end
end
