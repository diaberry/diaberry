require "test_helper"

class OnboardingTest < ActionDispatch::IntegrationTest
  test "the welcome step offers the setup button and a way back in" do
    get onboarding_path

    assert_response :success
    assert_select "span", text: "Diabetes data, made simple."
    assert_select "a[href=?]", new_session_path, text: "Sign in with your passkey"
  end

  test "each step remembers what the one before collected" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }
    assert_redirected_to onboarding_path(step: "photo")

    patch onboarding_path(step: "photo"), params: { action_name: "skip" }
    assert_redirected_to onboarding_path(step: "dob")

    patch onboarding_path(step: "dob"),
          params: { onboarding: { dob_day: "14", dob_month: "3", dob_year: "2001" } }
    assert_redirected_to onboarding_path(step: "type")

    patch onboarding_path(step: "type"),
          params: { onboarding: { diabetes_type: "t1", diagnosis_year: "2025" }, action_name: "stay" }
    patch onboarding_path(step: "type")
    assert_redirected_to onboarding_path(step: "units")

    get onboarding_path(step: "done")
    assert_response :success
    assert_select "span", text: "Mia Molvik"
    assert_select "span", text: "14 Mar 2001"
    assert_select "span", text: "Type 1, diagnosed 2025"
  end

  test "the name step refuses to continue with nothing in it" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "  " } }

    assert_response :unprocessable_entity
  end

  test "a nonsense date of birth is refused in plain words" do
    patch onboarding_path(step: "dob"),
          params: { onboarding: { dob_day: "31", dob_month: "2", dob_year: "2001" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /not a date/
  end

  test "a date of birth in the future is dropped" do
    patch onboarding_path(step: "dob"),
          params: { onboarding: { dob_day: "1", dob_month: "1", dob_year: (Date.current.year + 1).to_s } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /in the future/
  end

  test "the date of birth step can be skipped" do
    patch onboarding_path(step: "dob"), params: { action_name: "skip" }

    assert_redirected_to onboarding_path(step: "type")
  end

  test "choosing mg dL re-renders the range in mg dL" do
    patch onboarding_path(step: "units"), params: { onboarding: { units: "mgdl" }, action_name: "stay" }

    get onboarding_path(step: "target")

    assert_response :success
    assert_select "#range-low", text: "70 mg/dL"
    assert_select "#range-high", text: "180 mg/dL"
    assert_select "span", text: /70 to 180 mg\/dL/
  end

  test "the range steppers move by a tenth of a mmol and respect the bounds" do
    patch onboarding_path(step: "target"), params: { onboarding: { bump: "low_up" }, action_name: "stay" }
    get onboarding_path(step: "target")
    assert_select "#range-low", text: "4.0 mmol/L"

    12.times do
      patch onboarding_path(step: "target"), params: { onboarding: { bump: "low_down" }, action_name: "stay" }
    end
    get onboarding_path(step: "target")
    # the bottom of the range never goes under 3.0 mmol/L
    assert_select "#range-low", text: "3.0 mmol/L"
  end

  test "the range keeps a full mmol between its ends" do
    40.times do
      patch onboarding_path(step: "target"), params: { onboarding: { bump: "high_down" }, action_name: "stay" }
    end
    get onboarding_path(step: "target")

    # low stays at 3.9, so high cannot come below 7.0
    assert_select "#range-high", text: "7.0 mmol/L"
  end

  test "the nightscout step refuses to continue with no address" do
    patch onboarding_path(step: "nightscout"), params: { onboarding: { nightscout_url: "" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /Paste the address/
  end

  test "a nightscout instance that says the secret is wrong is reported inline" do
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json}).to_return(status: 401)

    patch onboarding_path(step: "nightscout"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "nope" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /secret is wrong/
  end

  test "a working nightscout instance moves on to the summary" do
    stub_nightscout

    patch onboarding_path(step: "nightscout"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret" } }

    assert_redirected_to onboarding_path(step: "done")

    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }
    get onboarding_path(step: "done")
    assert_select "span", text: "mia-cgm.example.com"
  end

  test "the summary step is unreachable before there is a name" do
    get onboarding_path(step: "done")

    assert_response :success
    assert_select "h1", text: "What is your name?"
  end

  test "passkey options are refused before the wizard has a name" do
    post options_passkeys_path

    assert_response :forbidden
  end

  test "passkey options are offered once there is a name" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }

    post options_passkeys_path

    assert_response :success
    options = response.parsed_body
    assert options["challenge"].present?
    assert_equal "required", options.dig("authenticatorSelection", "userVerification")
    assert_equal "required", options.dig("authenticatorSelection", "residentKey")
  end

  test "creating an account without a passkey creates nothing" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }

    patch onboarding_path(step: "done"), params: { action_name: "create", credential: "" }

    assert_response :unprocessable_entity
    assert_equal 0, User.count
  end

  private

  def stub_nightscout
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json})
      .to_return(body: '{"status":"ok"}', headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/profile.json})
      .to_return(body: [ { "store" => { "D" => { "timezone" => "Europe/Oslo" } } } ].to_json, headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/entries/sgv.json})
      .to_return(body: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ].to_json, headers: json)
  end
end
