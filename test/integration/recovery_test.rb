require "test_helper"

class RecoveryTest < ActionDispatch::IntegrationTest
  setup { @user = create_user }

  test "a fresh recovery link signs you in and lands on the profile page" do
    get recovery_path(Recovery.mint(@user))

    assert_redirected_to profile_path
    assert_match(/Add a passkey now/, flash[:notice])

    get diary_path
    assert_response :success
  end

  # The link lands in terminal scrollback and shell history. It must be worth
  # nothing the moment it has been used.
  test "a recovery link works exactly once" do
    token = Recovery.mint(@user)

    get recovery_path(token)
    assert_redirected_to profile_path

    reset!

    get recovery_path(token)
    assert_redirected_to new_session_path
    assert_match(/expired/, flash[:alert])

    get diary_path
    assert_redirected_to new_session_path
  end

  test "minting a new link cancels the one before it" do
    first = Recovery.mint(@user)
    second = Recovery.mint(@user)

    get recovery_path(first)
    assert_redirected_to new_session_path

    get recovery_path(second)
    assert_redirected_to profile_path
  end

  test "spending a link clears the nonce it was minted with" do
    token = Recovery.mint(@user)
    assert @user.reload.recovery_nonce.present?

    assert_equal @user, Recovery.spend(token)
    assert_nil @user.reload.recovery_nonce

    assert_nil Recovery.spend(token)
  end

  test "an expired link is refused" do
    stale = Recovery.mint(@user)

    travel 16.minutes do
      get recovery_path(stale)

      assert_redirected_to new_session_path
      assert_match(/expired/, flash[:alert])
    end
  end

  test "a tampered link is refused" do
    get recovery_path("#{Recovery.mint(@user)}x")

    assert_redirected_to new_session_path
  end

  # An account still exists — otherwise the routing gate answers first — but
  # the id inside the token belongs to nobody.
  test "a link for a user who no longer exists is refused" do
    token = Rails.application.message_verifier(Recovery::PURPOSE)
                 .generate({ user_id: @user.id + 999, nonce: SecureRandom.hex(16) },
                           expires_in: 15.minutes)

    get recovery_path(token)

    assert_redirected_to new_session_path
  end

  # A correctly signed token for the right user is still worthless if its nonce
  # is not the one on file.
  test "a signed token carrying the wrong nonce is refused" do
    Recovery.mint(@user)
    forged = Rails.application.message_verifier(Recovery::PURPOSE)
                  .generate({ user_id: @user.id, nonce: SecureRandom.hex(16) },
                            expires_in: 15.minutes)

    get recovery_path(forged)

    assert_redirected_to new_session_path
  end

  # A setup link opens an empty app; a recovery link opens someone's record.
  # Different verifier purposes keep them from ever being swapped.
  test "a setup link is not a recovery link" do
    setup_link = Rails.application.message_verifier(SetupAuthorization::TOKEN_PURPOSE)
                      .generate({ minted_at: Time.current.iso8601 }, expires_in: 15.minutes)

    get recovery_path(setup_link)

    assert_redirected_to new_session_path
  end
end
