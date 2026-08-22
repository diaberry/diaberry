require "test_helper"

class OnboardingTest < ActionDispatch::IntegrationTest
  # No "been here before" link: onboarding only exists while there is no
  # account, and the sign-in screen sends you straight back here when there is
  # none — so the link went in a circle.
  test "the welcome step offers the setup button, and nothing to sign in with" do
    get onboarding_path

    assert_response :success
    assert_select "span", text: "Diabetes data, made simple."
    assert_select "a[href=?]", new_session_path, 0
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
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/entries})
      .to_return(body: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ].to_json, headers: json)
  end
  # A photo has to survive the step it is chosen on. file_field_tag is not the
  # builder's own field, so the form did not know it was carrying a file and
  # went up without an enctype.
  test "a photo chosen on the photo step is kept and shown" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia M" } }
    photo = Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/icon-192.png"),
                                         "image/png")

    assert_difference "ActiveStorage::Blob.count", 1 do
      patch onboarding_path(step: "photo"),
            params: { action_name: "stay", onboarding: { photo: photo } }
    end

    follow_redirect!
    assert_select "img.photo--96"
    assert_select "form[enctype=?]", "multipart/form-data"
  end

  # The photo route is open before an account exists, so a bad upload must be
  # refused before any blob lands on disk — not at account creation.
  test "a file that is not an image is refused before any blob is written" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia M" } }
    file = Rack::Test::UploadedFile.new(Rails.root.join("README.md"), "text/markdown")

    assert_no_difference "ActiveStorage::Blob.count" do
      patch onboarding_path(step: "photo"),
            params: { action_name: "stay", onboarding: { photo: file } }
    end

    assert_response :unprocessable_entity
    assert_match(/does not look like a photo/, response.body)
  end

  # The wizard is reachable before an account exists, so the one step that
  # writes bytes to disk gets a ceiling of its own (SPEC §6.5).
  test "uploading photos over and over is rate limited" do
    11.times do
      patch onboarding_path(step: "photo"), params: { action_name: "stay", onboarding: {
        photo: Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/icon-192.png"),
                                            "image/png")
      } }
    end

    assert_response :too_many_requests
  end

  # Nudging the target range is forty taps of a button; it must not be mistaken
  # for an attack.
  test "the rest of the wizard is not rate limited" do
    40.times do
      patch onboarding_path(step: "target"), params: { onboarding: { bump: "high_down" },
                                                       action_name: "stay" }
    end

    assert_response :redirect
  end

  # Choosing a second photo used to leave the first one on disk until the
  # nightly sweep of unattached blobs.
  test "a replaced photo does not linger on disk" do
    photo = -> {
      Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/icon-192.png"), "image/png")
    }

    patch onboarding_path(step: "photo"), params: { action_name: "stay",
                                                    onboarding: { photo: photo.call } }
    first = ActiveStorage::Blob.last

    assert_enqueued_with job: ActiveStorage::PurgeJob do
      patch onboarding_path(step: "photo"), params: { action_name: "stay",
                                                      onboarding: { photo: photo.call } }
    end

    assert_not_equal first.id, ActiveStorage::Blob.last.id
  end

  test "skipping the photo step lets go of the one already chosen" do
    patch onboarding_path(step: "photo"), params: { action_name: "stay", onboarding: {
      photo: Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/icon-192.png"),
                                          "image/png")
    } }

    assert_enqueued_with job: ActiveStorage::PurgeJob do
      patch onboarding_path(step: "photo"), params: { action_name: "skip" }
    end
  end

  test "a stray string in the photo field is refused, not a crash" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia M" } }

    assert_no_difference "ActiveStorage::Blob.count" do
      patch onboarding_path(step: "photo"),
            params: { action_name: "stay", onboarding: { photo: "not-a-file" } }
    end

    assert_response :unprocessable_entity
  end

  # Resizing wants libvips on the machine, which a plain bundle install does not
  # bring. Without it the page served the original rather than falling over.
  test "a photo still shows where nothing can resize it" do
    Avatar.singleton_class.alias_method :real_resizes?, :resizes?
    Avatar.define_singleton_method(:resizes?) { false }

    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia M" } }
    patch onboarding_path(step: "photo"), params: { action_name: "stay", onboarding: {
      photo: Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/icon-192.png"),
                                          "image/png") } }

    follow_redirect!

    assert_response :success
    assert_select "img.photo--96"
  ensure
    Avatar.define_singleton_method(:resizes?) { real_resizes? }
  end

  # The ring travels from where the step before left it rather than appearing at
  # its new length. SVG's own animation: every step is a new page, so a CSS
  # transition has nothing to go from.
  test "the progress ring is told where it is coming from" do
    get onboarding_path(step: "units")

    assert_select ".berry-ring circle[stroke-dasharray]"
    assert_match(/<animate attributeName="stroke-dasharray"/, response.body)
    assert_match(/from="72\.7 169\.6"\s+to="96\.9 169\.6"/m, response.body)
  end

  test "the first step has nothing to animate from" do
    get onboarding_path(step: "name")

    assert_no_match(/<animate/, response.body)
  end
  # form_with without a block emits the opening tag and nothing else. Three
  # steps did that for the form Continue posts, so the footer was parsed inside
  # it and the Back button's own form — a form inside a form — was dropped by
  # the parser. Back did nothing at all on those steps.
  test "every step closes the forms it opens" do
    Onboarding::State::STEPS.each do |step|
      get onboarding_path(step: step)

      opened = response.body.scan("<form").length
      closed = response.body.scan("</form>").length
      assert_equal opened, closed, "#{step} leaves a form open"
    end
  end

  test "the Back button belongs to a form of its own, on every step it appears" do
    %w[photo dob type units target nightscout].each do |step|
      get onboarding_path(step: step)

      assert_select "form.button_to button", text: "Back", count: 1, message: step
    end
  end

  test "the first question has nothing to go back to" do
    get onboarding_path(step: "name")

    assert_select "button", text: "Back", count: 0
  end

  # Reports carry a date of birth, so the wizard asks rather than offering to
  # move past it.
  test "the date of birth cannot be skipped" do
    get onboarding_path(step: "dob")
    assert_select "button", text: "Skip for now", count: 0

    patch onboarding_path(step: "dob"), params: { onboarding: { dob_day: "", dob_month: "",
                                                                dob_year: "" } }

    assert_response :unprocessable_entity
    assert_select "h1", text: "When were you born?"
  end

  test "a date of birth carries the wizard on" do
    patch onboarding_path(step: "dob"),
          params: { onboarding: { dob_day: "14", dob_month: "3", dob_year: "2001" } }

    assert_redirected_to onboarding_path(step: "type")
  end

  test "the questions read the way we want them to" do
    get onboarding_path(step: "dob")
    assert_select "p", text: "Will be used only for generating reports for your clinic."

    get onboarding_path(step: "type")
    assert_select "h1", text: "Which diabetes type you have?"
    assert_select ".choice span", text: "Something else", count: 0
    assert_select ".choice", 4

    get onboarding_path(step: "units")
    assert_select "h1", text: "How do you read your glucose?"
  end
  # The year goes on every report next to the type, so the wizard asks for both.
  test "the type step wants a type and a year" do
    get onboarding_path(step: "type")
    assert_select "select[name=?][required]", "onboarding[diagnosis_year]"
    assert_select "select option", text: "Not sure", count: 0

    patch onboarding_path(step: "type")
    assert_response :unprocessable_entity
    assert_select ".notice--alert"

    patch onboarding_path(step: "type"), params: { action_name: "stay",
                                                   onboarding: { diabetes_type: "t1" } }
    follow_redirect!
    patch onboarding_path(step: "type")
    assert_response :unprocessable_entity, "a type on its own is not enough"

    patch onboarding_path(step: "type"), params: { onboarding: { diagnosis_year: "2025" } }
    assert_redirected_to onboarding_path(step: "units")
  end

  test "a refused step says what it is waiting for" do
    patch onboarding_path(step: "dob"), params: { onboarding: { dob_day: "" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /date of birth/
  end
end
