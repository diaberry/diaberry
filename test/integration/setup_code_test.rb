require "test_helper"

# A gated Diaberry with no terminal to print the setup link on, such as a
# one-click template, hands its owner a code instead (Diaberry.setup_code,
# SPEC §6.1). The closed door grows a box for it; the code opens the same door
# for the same half hour and dies when the account is claimed. Without a code
# nothing of this exists.
class SetupCodeTest < ActionDispatch::IntegrationTest
  CODE = "k3v9-trail-ember-9q2x-brisk".freeze

  def with_code(code = CODE)
    gated_was = Diaberry.gated_setup
    code_was = Diaberry.setup_code
    Diaberry.gated_setup = true
    Diaberry.setup_code = code
    yield
  ensure
    Diaberry.gated_setup = gated_was
    Diaberry.setup_code = code_was
  end

  test "with a code, the closed door welcomes you and has a box for it" do
    with_code do
      get onboarding_path

      assert_response :forbidden
      assert_select "h1", text: "Welcome to Diaberry."
      assert_select "p", text: "Paste your setup code to begin."
      assert_select "form#setup-code[action=?][method=post]", setup_code_path do
        assert_select "input.input--lg[name=code][autocomplete=off]"
      end
      assert_select "button[form=setup-code]", text: "Continue"
      assert_select "code", text: "docker logs diaberry", count: 0
    end
  end

  test "the page keeps to a title, one line and the buttons, and names no setting" do
    with_code do
      get onboarding_path

      assert_select ".onboard__head p", count: 1
      assert_select ".onboard__signin", count: 0
      assert_select "code", count: 0
      assert_no_match(/SETUP_CODE/, response.body)
    end
  end

  # Railway puts the ids of the project, service and environment into every
  # service it runs; the page only needs to know that one of them is there.
  def on_railway
    was = ENV["RAILWAY_PROJECT_ID"]
    ENV["RAILWAY_PROJECT_ID"] = "3f0c1d52-8a4e-4b7a-9d1e-0c2b6a7f8e91"
    yield
  ensure
    ENV["RAILWAY_PROJECT_ID"] = was
  end

  test "on Railway the page says why it asks, then lists the three clicks in Railway's own words" do
    on_railway do
      with_code do
        get onboarding_path

        assert_select ".onboard__head p", count: 1, text: /First, a quick check that it's you\./
        assert_select "ol.onboard__steps li", count: 3
        assert_select "ol.onboard__steps li:nth-child(1)", text: "Go back to your Railway tab"
        assert_select "ol.onboard__steps li:nth-child(2)", text: "Click Diaberry, then Variables"
        assert_select "ol.onboard__steps li:nth-child(3)", text: "Copy SETUP_CODE and paste it below"
        assert_select "ol.onboard__steps strong", text: "SETUP_CODE"
      end
    end
  end

  test "even on Railway nothing on the page leads out" do
    on_railway do
      with_code do
        get onboarding_path

        assert_select "a", count: 0
        assert_select "[target=_blank]", count: 0
      end
    end
  end

  test "off Railway the line is the plain one, and does not name Railway" do
    with_code do
      get onboarding_path

      assert_select ".onboard__head p", text: "Paste your setup code to begin."
      assert_select "ol", count: 0
      assert_no_match(/Railway/, response.body)
    end
  end

  test "anywhere else there is no link out at all" do
    with_code do
      get onboarding_path

      assert_select "a", count: 0
    end
  end

  IPHONE = { "User-Agent" => "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) " \
                             "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1" }.freeze

  test "a phone is asked for a computer before there is any box to paste into" do
    with_code do
      get onboarding_path, headers: IPHONE

      assert_response :forbidden
      assert_select "h1", text: "The first setup is best on a computer."
      assert_select "p", text: /Open this address there and paste your setup code\./
      assert_select "form#setup-code", count: 0
      assert_select "input[name=code]", count: 0
    end
  end

  test "a code posted from a phone is refused and opens nothing" do
    with_code do
      post setup_code_path, params: { code: CODE }, headers: IPHONE
      assert_response :forbidden

      get onboarding_path
      assert_response :forbidden
      assert_select "h1", text: "Welcome to Diaberry."
    end
  end

  test "a computer on the same code still gets the box" do
    with_code do
      get onboarding_path

      assert_select "form#setup-code"
      assert_select "h1", text: "The first setup is best on a computer.", count: 0
    end
  end

  test "a phone with no code set meets the closed door it always met" do
    Diaberry.gated_setup = true
    get onboarding_path, headers: IPHONE

    assert_response :forbidden
    assert_select "span", text: "Not set up yet."
    assert_select "h1", text: "The first setup is best on a computer.", count: 0

    post setup_code_path, params: { code: CODE }, headers: IPHONE
    assert_response :not_found
  ensure
    Diaberry.gated_setup = false
  end

  test "a phone that opens the setup link, code or no code, still gets the wizard's own answer" do
    with_code do
      get setup_path(SetupLink.token), headers: IPHONE
      assert_redirected_to onboarding_path

      get onboarding_path, headers: IPHONE
      assert_response :success
      assert_select "h1", text: "The first setup is best on a computer."
    end
  end

  test "a pasted code is never written to the log, right or wrong" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

    assert_equal({ "code" => "[FILTERED]" }, filter.filter({ "code" => CODE }))
    assert_equal({ "country_code" => "NO" }.keys, filter.filter({ "country_code" => "NO" }).keys)
    assert_equal "NO", filter.filter({ "country_code" => "NO" })["country_code"]
  end

  test "a guesser gets ten tries a minute and no more" do
    with_code do
      10.times { post setup_code_path, params: { code: "guess" } }
      assert_response :unprocessable_entity

      post setup_code_path, params: { code: CODE }
      assert_response :too_many_requests
    end
  end
end
