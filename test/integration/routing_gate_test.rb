require "test_helper"

class RoutingGateTest < ActionDispatch::IntegrationTest
  test "with no account every screen leads to onboarding" do
    get root_path
    assert_redirected_to onboarding_path

    get diary_path
    assert_redirected_to onboarding_path

    get onboarding_path
    assert_response :success
    assert_select "span", text: "Diabetes data, made simple."
  end

  test "the sign in screen sends you to onboarding while there is no account" do
    get new_session_path
    assert_redirected_to onboarding_path
  end

  test "onboarding is gone once an account exists" do
    create_user

    get onboarding_path
    assert_response :not_found
  end

  test "with an account but no session everything leads to the passkey screen" do
    create_user

    get diary_path
    assert_redirected_to new_session_path

    get new_session_path
    assert_response :success
  end
end
