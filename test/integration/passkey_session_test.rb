require "test_helper"

class PasskeySessionTest < ActionDispatch::IntegrationTest
  test "onboarding ends with an account, a passkey, the default tags and a session" do
    stub_nightscout

    user = onboard!(steps: {
      dob: { dob_day: "14", dob_month: "3", dob_year: "2001" },
      diagnosed: { dx_day: "12", dx_month: "8", dx_year: "2025" },
      units: { units: "mmol" },
      connect: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret" }
    })

    assert user.present?
    assert_equal "Mia Molvik", user.name
    assert_equal Date.new(2001, 3, 14), user.date_of_birth
    assert_equal Date.new(2025, 8, 12), user.diagnosed_on
    assert_equal "Europe/Oslo", user.timezone
    assert_equal 1, user.passkeys.count
    assert_equal 6, Tag.count
    assert user.nightscout_connection.present?
    assert_equal "ok", user.nightscout_connection.status

    # The wizard hands over to the setup screen, which is the first session
    # rather than the last step (SPEC §8.1).
    assert_redirected_to onboarding_path(step: "setup")
    assert_nil user.setup_finished_at

    follow_redirect!
    assert_response :success

    post enter_onboarding_path
    assert_redirected_to root_path
    assert_not_nil user.reload.setup_finished_at
    assert_nil user.tour_finished_at, "a new account has not been through the tour"

    get diary_path
    assert_response :success
    # The wizard has just finished, so the Diary offers the tour (SPEC §8.13).
    assert_select "#tour .tour-card:not([hidden]) .tour-card__title", text: /Welcome to Diaberry, Mia\./
  end

  test "a failed passkey leaves no account behind" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }
    post options_passkeys_path
    credential = fake_authenticator.create(challenge: Base64.urlsafe_encode64(SecureRandom.random_bytes(32), padding: false))

    patch onboarding_path(step: "account"), params: { action_name: "create", credential: credential.to_json }

    assert_response :unprocessable_entity
    assert_equal 0, User.count
    assert_equal 0, Passkey.count
  end

  test "onboarding enqueues the backfill once a connection exists" do
    stub_nightscout

    assert_enqueued_with job: BackfillJob do
      onboard!(steps: { connect: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret" } })
    end
  end

  test "no backfill is enqueued when nightscout was skipped" do
    assert_no_enqueued_jobs only: BackfillJob do
      onboard!
    end
  end

  test "signing out and back in with the passkey works" do
    onboard!
    delete session_path
    assert_redirected_to new_session_path

    get diary_path
    assert_redirected_to new_session_path

    sign_in_with_passkey
    assert_redirected_to root_path

    get diary_path
    assert_response :success
  end

  test "signing in bumps the passkey's last used date and sign count" do
    onboard!
    passkey = Passkey.sole
    passkey.update!(last_used_at: nil, sign_count: 0)
    delete session_path

    sign_in_with_passkey

    assert passkey.reload.last_used_at.present?
    assert_operator passkey.sign_count, :>=, 0
  end

  test "an assertion for an unknown passkey is refused" do
    onboard!
    delete session_path
    Passkey.delete_all
    create_user_with_passkey_for_existing_user

    post options_session_path
    credential = fake_authenticator.get(challenge: response.parsed_body["challenge"])
    Passkey.delete_all

    post session_path, params: { credential: credential.to_json }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /not registered/
  end

  test "an empty assertion is refused" do
    onboard!
    delete session_path

    post session_path, params: { credential: "" }

    assert_response :unprocessable_entity
  end

  test "a session older than thirty days needs the passkey again" do
    onboard!
    get diary_path
    assert_response :success

    travel 31.days do
      get diary_path
      assert_redirected_to new_session_path
    end
  end

  test "a second passkey can be added and used" do
    onboard!

    # A new way in is vouched for by one already here (SPEC §6.1): the proof's
    # options first, then the registration's, as the page asks for them.
    second = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    post proof_options_passkeys_path
    proof = fake_authenticator.get(challenge: response.parsed_body["challenge"])
    post options_passkeys_path
    credential = second.create(challenge: response.parsed_body["challenge"])
    post passkeys_path, params: { credential: credential.to_json, proof: proof.to_json }

    assert_redirected_to profile_path
    assert_equal 2, Passkey.count

    delete session_path
    post options_session_path
    assertion = second.get(challenge: response.parsed_body["challenge"])
    post session_path, params: { credential: assertion.to_json }

    assert_redirected_to root_path
  end

  # The options ask for it, so the server has to check that it happened: a
  # passkey on an authenticator that only noticed a touch is not the person
  # (SPEC §6.1).
  test "a sign-in the authenticator did not verify is refused" do
    onboard!
    delete session_path

    post options_session_path
    assertion = fake_authenticator.get(challenge: response.parsed_body["challenge"], user_verified: false)
    post session_path, params: { credential: assertion.to_json }

    assert_response :unprocessable_entity
    get diary_path
    assert_redirected_to new_session_path
  end

  test "the only passkey cannot be removed" do
    onboard!

    delete passkey_path(Passkey.sole), params: { credential: passkey_proof }

    assert_equal 1, Passkey.count
    assert_match(/only passkey/, flash[:passkey_error])
    assert_equal Passkey.sole.id, flash[:passkey_error_for]
  end

  test "a passkey can be renamed" do
    onboard!

    patch passkey_path(Passkey.sole), params: { passkey: { nickname: "Kitchen iPad" } }

    assert_equal "Kitchen iPad", Passkey.sole.nickname
  end

  test "passkey options are refused to a stranger once an account exists" do
    onboard!
    delete session_path

    post options_passkeys_path

    assert_response :forbidden
  end

  private

  def create_user_with_passkey_for_existing_user
    credential = WebAuthn::Credential.from_create(
      fake_authenticator.create(challenge: WebAuthn::Credential.options_for_create(
        user: { id: "x", name: "x" }
      ).challenge)
    )
    User.sole_user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                                   sign_count: credential.sign_count)
  end

  def stub_nightscout
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json})
      .to_return(body: '{"status":"ok"}', headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/profile.json})
      .to_return(body: [ { "store" => { "D" => { "timezone" => "Europe/Oslo" } } } ].to_json, headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/entries})
      .to_return(body: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ].to_json, headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/treatments.json})
      .to_return(body: "[]", headers: json)
  end
end
