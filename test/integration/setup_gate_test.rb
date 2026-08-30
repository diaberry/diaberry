require "test_helper"

# The window between a deploy finishing and the wizard being walked: on a
# public address, whoever answers the six questions first owns the account
# (SPEC §6.1). Gated deployments keep both passkey-less doors shut until a
# setup link is minted over SSH.
class SetupGateTest < ActionDispatch::IntegrationTest
  def gated
    was = Diaberry.gated_setup
    Diaberry.gated_setup = true
    yield
  ensure
    Diaberry.gated_setup = was
  end

  def setup_token
    SetupLink.token
  end

  # ---- ungated, which is how you develop ---------------------------------

  test "development and test are never gated" do
    assert_not Diaberry.gated_setup, "the wizard is the front door while you build"

    get onboarding_path

    assert_response :success
  end

  # ---- the closed door ---------------------------------------------------

  test "a stranger meets a closed door instead of the wizard" do
    gated do
      get onboarding_path

      assert_response :forbidden
      assert_select "span", text: "Not set up yet."
      assert_select "code", text: "docker logs diaberry"
    end
  end

  test "a stranger cannot answer the wizard's questions either" do
    gated do
      patch onboarding_path(step: "name"), params: { onboarding: { name: "Intruder" } }

      assert_response :forbidden
      assert_equal 0, User.count
    end
  end

  test "a stranger cannot claim an account that has no passkey yet" do
    create_user

    gated do
      post claim_options_path
      assert_response :forbidden

      post claim_path, params: { credential: "{}" }
      assert_response :forbidden
    end

    assert_equal 0, Passkey.count
  end

  test "the sign in screen does not offer a passkey it would refuse to register" do
    create_user

    gated do
      get new_session_path

      assert_response :success
      assert_select "button", text: "Set up a passkey", count: 0
    end
  end

  # ---- the key -----------------------------------------------------------

  test "a setup link opens the wizard" do
    gated do
      get setup_path(setup_token)
      assert_redirected_to onboarding_path

      follow_redirect!
      assert_response :success
      assert_select "span", text: "Diabetes data, made simple."
    end
  end

  test "the link opens the wizard for the whole walk, not just the first page" do
    gated do
      get setup_path(setup_token)

      user = onboard!(steps: { "dob" => { dob_day: "14", dob_month: "3", dob_year: "2001" } })

      assert_equal "Mia Molvik", user&.name
      assert_equal 1, Passkey.count
    end
  end

  test "a setup link on an unclaimed account opens the claim flow instead" do
    create_user

    gated do
      get setup_path(setup_token)
      assert_redirected_to new_session_path

      follow_redirect!
      assert_select "button", text: "Set up a passkey"

      post claim_options_path
      assert_response :success
    end
  end

  # The link's deadline is the claim, not a clock: scrollback cannot go
  # stale while the app is still an empty door (SPEC §6.1).
  test "a setup link outlives any clock while the account is unclaimed" do
    gated do
      old = setup_token

      travel 1.year do
        get setup_path(old)

        assert_redirected_to onboarding_path
      end
    end
  end

  test "every setup link dies the moment the account is claimed" do
    minted_before = setup_token

    gated do
      get setup_path(setup_token)
      onboard!

      reset!
      get setup_path(minted_before)

      assert_redirected_to new_session_path
      get onboarding_path
      assert_response :forbidden
    end
  end

  test "a tampered setup link is refused" do
    gated do
      get setup_path("#{setup_token}x")

      assert_response :unprocessable_entity

      get onboarding_path
      assert_response :forbidden
    end
  end

  # The two links are signed with different verifier purposes, so neither can
  # ever be spent as the other.
  test "a recovery link is not a setup link" do
    user = create_user
    recovery = Rails.application.message_verifier(:passkey_recovery)
                    .generate({ user_id: user.id }, expires_in: 15.minutes)

    gated do
      get setup_path(recovery)

      assert_response :unprocessable_entity
    end
  end

  test "the window closes again after half an hour" do
    gated do
      get setup_path(setup_token)
      follow_redirect!
      assert_response :success

      travel SetupAuthorization::WINDOW + 1.minute do
        get onboarding_path

        assert_response :forbidden
      end
    end
  end

  test "the setup link is rate limited" do
    gated do
      11.times { get setup_path("nonsense") }

      assert_response :too_many_requests
    end
  end

  # ---- starting over -----------------------------------------------------

  # Deleting your own account proves you owned it, so the wizard opens again
  # without an SSH round trip.
  test "deleting the account lets you walk the wizard again with no link" do
    create_user_with_passkey
    sign_in_with_passkey

    gated do
      delete account_path, params: { confirm: "DELETE", credential: passkey_proof }
      assert_redirected_to onboarding_path

      follow_redirect!
      assert_response :success
      assert_equal 0, User.count
    end
  end

  test "a stranger who arrives after the deletion still meets the closed door" do
    create_user_with_passkey
    sign_in_with_passkey

    gated do
      delete account_path, params: { confirm: "DELETE", credential: passkey_proof }

      # A different browser: no window in its session.
      reset!

      get onboarding_path
      assert_response :forbidden
    end
  end

  # Being signed in is itself authorisation; the setup screen the wizard hands
  # over to must survive the gate (SPEC §8.1).
  test "the setup screen still opens for the person who just finished" do
    gated do
      get setup_path(setup_token)
      onboard!

      get onboarding_path(step: "setup")

      assert_response :success
      assert_nil User.sole_user.setup_finished_at
    end
  end
end
