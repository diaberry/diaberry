require "test_helper"

# The three things a signed-in device cannot do on the strength of its session
# alone: carry off the archive, remove a way in, erase the account. A thirty-day
# session is what makes this necessary — someone holding an unlocked phone can
# read your glucose, and should not be able to walk away with five years of it
# or lock you out of it (SPEC §6.1).
class FreshPasskeyTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey
    Current.user = @user
    sign_in_with_passkey
  end

  def second_passkey
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Other device")
  end

  test "the archive needs the device in your hand" do
    post csv_export_path(span: "14")
    assert_redirected_to profile_path
    assert_match(/needs your passkey/, flash[:alert])

    post json_export_path(span: "all")
    assert_redirected_to profile_path
  end

  test "the archive downloads with a fresh assertion" do
    post csv_export_path(span: "14"), params: { credential: passkey_proof }

    assert_response :success
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert_match(/date,time,glucose,unit/, response.body)
  end

  test "erasing the account needs it too, typed word and all" do
    delete account_path, params: { confirm: "DELETE" }

    assert_redirected_to profile_path
    assert_match(/needs your passkey/, flash[:alert])
    assert User.exists?, "the account should still be here"
  end

  test "removing a passkey needs it" do
    second_passkey

    delete passkey_path(@user.passkeys.first)

    assert_equal 2, @user.passkeys.count
    assert_match(/needs your passkey/, flash[:alert])
  end

  # The refusal that has nothing to do with identity comes first: being asked
  # for a fingerprint and then told it was never possible is two steps for one
  # no.
  test "the only passkey is refused before anything is asked of your device" do
    delete passkey_path(@user.passkeys.first)

    assert_match(/only passkey/, flash[:alert])
  end

  test "a proof cannot be replayed" do
    proof = passkey_proof

    post csv_export_path(span: "14"), params: { credential: proof }
    assert_response :success

    post csv_export_path(span: "14"), params: { credential: proof }
    assert_redirected_to profile_path, "the challenge is spent, so the second one must fail"
  end

  test "a credential that is not registered here proves nothing" do
    stranger = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    post options_session_path
    challenge = response.parsed_body["challenge"]
    stranger.create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)

    post csv_export_path(span: "14"),
         params: { credential: stranger.get(challenge: challenge).to_json }

    assert_redirected_to profile_path
  end

  # Every one of these is a session away from a stranger: the routing gate
  # answers first, so nobody is ever asked to prove whose device it is.
  test "with no session at all the gate answers, not the passkey check" do
    delete session_path

    post csv_export_path(span: "14")

    assert_redirected_to new_session_path
  end
end
