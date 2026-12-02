require "test_helper"

# An account with no passkey — which is what `dev:seed_synthetic` leaves behind
# — must not be a dead end: onboarding is gone the moment a user row exists,
# so the sign-in screen has to offer the first passkey instead.
class UnclaimedAccountTest < ActionDispatch::IntegrationTest
  test "an account with no passkey is unclaimed" do
    assert_not Account.unclaimed?, "no account at all is not unclaimed"

    user = create_user

    assert Account.unclaimed?

    user.passkeys.create!(external_id: "abc", public_key: "key")

    assert_not Account.unclaimed?
  end

  test "the sign in screen offers to set up the first passkey" do
    create_user

    get diary_path
    assert_redirected_to new_session_path

    follow_redirect!
    assert_response :success
    assert_select "span", text: "One thing left."
    assert_select "button", text: "Set up a passkey"
    assert_select "button", text: "Sign in with your passkey", count: 0
  end

  test "claiming the account registers a passkey and signs you in" do
    user = create_user

    post claim_options_path
    assert_response :success
    credential = fake_authenticator.create(challenge: response.parsed_body["challenge"])

    post claim_path, params: { credential: credential.to_json }

    assert_redirected_to root_path
    assert_equal 1, user.passkeys.count
    assert_equal "You are set up. This device can open Diaberry now.", flash[:notice]

    get diary_path
    assert_response :success
  end

  test "a passkey the authenticator did not verify cannot claim the account" do
    user = create_user

    post claim_options_path
    credential = fake_authenticator.create(challenge: response.parsed_body["challenge"], user_verified: false)
    post claim_path, params: { credential: credential.to_json }

    assert_redirected_to new_session_path
    assert_equal 0, user.passkeys.count
    assert Account.unclaimed?
  end

  test "a claimed account goes back to asking for the passkey" do
    create_user
    post claim_options_path
    credential = fake_authenticator.create(challenge: response.parsed_body["challenge"])
    post claim_path, params: { credential: credential.to_json }
    delete session_path

    get new_session_path

    assert_select "span", text: "Welcome back to Diaberry."
    assert_select "button", text: "Sign in with your passkey"
    assert_select "button", text: "Set up a passkey", count: 0
  end

  # The whole point: the door closes the moment there is a credential to guard.
  test "a stranger cannot claim an account that already has a passkey" do
    user = create_user_with_passkey

    post claim_options_path
    assert_response :forbidden

    second = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    raw = second.create(challenge: Base64.urlsafe_encode64(SecureRandom.random_bytes(32), padding: false))
    post claim_path, params: { credential: raw.to_json }

    assert_response :forbidden
    assert_equal 1, user.passkeys.count
  end

  test "adding a further passkey still needs a session" do
    create_user_with_passkey

    post options_passkeys_path
    assert_response :forbidden

    post passkeys_path, params: { credential: "" }
    assert_redirected_to new_session_path
  end

  test "with no account at all the claim flow sends you to the wizard" do
    post claim_options_path

    assert_redirected_to onboarding_path
    assert_equal 0, Passkey.count
  end

  test "onboarding stays out of reach for an unclaimed account" do
    create_user

    get onboarding_path

    assert_response :not_found
  end
end
