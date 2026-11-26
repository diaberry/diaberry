require "test_helper"

# Setting up is done at a computer (SPEC §8.1). While there is no account, a
# phone meets one page that says so, in place of a wizard it cannot finish; once
# there is an account the same phone is the whole point, and nothing here
# touches it.
class OnboardingOnAPhoneTest < ActionDispatch::IntegrationTest
  IPHONE  = { "User-Agent" => "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) " \
                              "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 " \
                              "Mobile/15E148 Safari/604.1" }.freeze
  ANDROID = { "User-Agent" => "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " \
                              "(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36" }.freeze
  TABLET  = { "User-Agent" => "Mozilla/5.0 (Linux; Android 13; SM-X700) AppleWebKit/537.36 " \
                              "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36" }.freeze
  # An iPad's default agent, and a phone's after "Request Desktop Website".
  MAC     = { "User-Agent" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " \
                              "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15" }.freeze

  HEADLINE = "The first setup is best on a computer."

  def gated
    was = Diaberry.gated_setup
    Diaberry.gated_setup = true
    yield
  ensure
    Diaberry.gated_setup = was
  end

  def assert_asked_for_a_computer
    assert_response :success
    assert_select "h1", text: HEADLINE
    assert_select "form", count: 0, message: "nothing here to answer"
  end

  # ---- the page -----------------------------------------------------------

  test "a phone meets the page instead of the wizard, on every step" do
    [ IPHONE, ANDROID ].each do |phone|
      %w[welcome name aid connect account].each do |step|
        get onboarding_path(step: step), headers: phone

        assert_asked_for_a_computer
      end
    end
  end

  test "it says what to do and where the phone comes in" do
    get onboarding_path, headers: IPHONE

    assert_select ".onboard__head p", text: /Diaberry works well on your phone, but we recommend/
    assert_select ".onboard__head p", text: /Once you're done, Diaberry shows you how to put it on your phone/
  end

  test "it names the setup link where there is one, and Diaberry where there is not" do
    get onboarding_path, headers: IPHONE
    assert_select ".onboard__head p", text: /Open Diaberry there\./
    assert_select ".onboard__head p", text: /setup link/, count: 0

    gated do
      get setup_path(SetupLink.token), headers: IPHONE
      # A copy: the redirect helper writes into the headers it is given.
      follow_redirect!(headers: IPHONE.dup)

      assert_select ".onboard__head p", text: /Open your setup link there\./
    end
  end

  # ---- no way through -----------------------------------------------------

  test "a phone cannot answer the wizard's questions" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }, headers: IPHONE
    assert_response :forbidden

    patch onboarding_path(step: "account"), params: { action_name: "create" }, headers: IPHONE
    assert_response :forbidden

    assert_equal 0, User.count
  end

  # Opening the link on a phone spends nothing, so the same link works on the
  # computer the page sends it to.
  test "opening the setup link on a phone leaves it good for the computer" do
    gated do
      token = SetupLink.token

      get setup_path(token), headers: IPHONE
      assert_redirected_to onboarding_path

      assert SetupLink.valid?(token)
      assert_equal 0, User.count
    end
  end

  # ---- what it is not -----------------------------------------------------

  test "a computer, a tablet, an iPad and a phone asking for the desktop site get the wizard" do
    [ {}, TABLET, MAC ].each do |headers|
      get onboarding_path, headers: headers

      assert_response :success
      assert_select "h1", text: HEADLINE, count: 0
      assert_select ".onboard__hero-lines", text: /Type 1 Diabetes\./
    end
  end

  test "a stranger at a gated address still meets the closed door, not this page" do
    gated do
      get onboarding_path, headers: IPHONE

      assert_response :forbidden
      assert_select "span", text: "Not set up yet."
      assert_select "h1", text: HEADLINE, count: 0
    end
  end

  test "once an account exists a signed-out phone still learns nothing" do
    create_user

    get onboarding_path, headers: IPHONE

    assert_response :not_found
  end

  # The phone that signs in is the product. If it lands on the setup screen
  # before the first session has handed over, it gets the screen.
  test "a phone signed in to an account that has not finished setting up reaches the setup screen" do
    user = create_user_with_passkey
    Current.user = user
    sign_in_with_passkey(headers: IPHONE)
    assert_nil user.reload.setup_finished_at

    get onboarding_path(step: "setup"), headers: IPHONE

    assert_response :success
    assert_select "h1", text: HEADLINE, count: 0
  end

  test "the claim flow does not ask which device it is on" do
    create_user

    post claim_options_path, headers: IPHONE

    assert_response :success
  end
end
