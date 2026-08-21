require "test_helper"

class RecoveryTest < ActionDispatch::IntegrationTest
  setup { @user = create_user }

  def token(expires_in: 15.minutes, payload: { user_id: @user.id })
    Rails.application.message_verifier(:passkey_recovery).generate(payload, expires_in: expires_in)
  end

  test "a fresh recovery link signs you in and lands on the profile page" do
    get recovery_path(token)

    assert_redirected_to profile_path
    assert_match(/Add a passkey now/, flash[:notice])

    get diary_path
    assert_response :success
  end

  test "an expired link is refused" do
    stale = token(expires_in: 15.minutes)

    travel 16.minutes do
      get recovery_path(stale)

      assert_redirected_to new_session_path
      assert_match(/expired/, flash[:alert])
    end
  end

  test "a tampered link is refused" do
    get recovery_path("#{token}x")

    assert_redirected_to new_session_path
  end

  test "a link for a user who no longer exists is refused" do
    stale = token(payload: { user_id: @user.id + 999 })

    get recovery_path(stale)

    assert_redirected_to new_session_path
  end
end
