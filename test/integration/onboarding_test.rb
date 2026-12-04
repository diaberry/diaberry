require "test_helper"

class OnboardingTest < ActionDispatch::IntegrationTest
  # The wizard now starts with the question that decides everything else, so
  # most of these walks need to be past it.
  def walk_to_the_questions(mode: "sidecar")
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    if mode == "sidecar"
      patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    else
      patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }
    end
  end

  # No "been here before" link: onboarding only exists while there is no
  # account, and the sign-in screen sends you straight back here when there is
  # none — so the link went in a circle.
  test "the welcome step offers the setup button, and nothing to sign in with" do
    get onboarding_path

    assert_response :success
    assert_select "span", text: "Type 1 Diabetes."
    assert_select "a[href=?]", new_session_path, 0
  end

  # It pointed at "name" and skipped every question the path hangs off, so a
  # person who let the intro play landed on "What is your name?" and Back
  # walked them into steps they had never been asked. Both ways out of the
  # intro - the timer and Skip - go where the path says.
  test "the intro hands over to the first question, not to the name step" do
    get onboarding_path(step: "intro")

    assert_response :success
    assert_select "[data-intro-url-value=?]", onboarding_path(step: "treatment")
    assert_select "a[href=?]", onboarding_path(step: "treatment"), text: "Skip"
    assert_select "[data-intro-url-value=?]", onboarding_path(step: "name"), 0
  end

  test "the intro says what Diaberry is, and never counts the steps" do
    get onboarding_path(step: "intro")

    assert_select ".onboard__intro", text: /helps you understand your diabetes/
    assert_select ".onboard__intro", text: /share with the people who care about you/
    assert_select ".onboard__intro", text: /no more than|shouldn't take more than 5 minutes/
    assert_select ".onboard__intro", text: /quick questions/, count: 0
  end

  test "each step remembers what the one before collected" do
    walk_to_the_questions

    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }
    assert_redirected_to onboarding_path(step: "photo")

    patch onboarding_path(step: "photo"), params: { action_name: "skip" }
    assert_redirected_to onboarding_path(step: "dob")

    patch onboarding_path(step: "dob"),
          params: { onboarding: { dob_day: "14", dob_month: "3", dob_year: "2001" } }
    assert_redirected_to onboarding_path(step: "diagnosed")

    patch onboarding_path(step: "diagnosed"),
          params: { onboarding: { dx_day: "12", dx_month: "8", dx_year: "2025" }, action_name: "stay" }
    patch onboarding_path(step: "diagnosed")
    assert_redirected_to onboarding_path(step: "units")

    state = Onboarding::State.load(session)
    assert_equal "Mia Molvik", state.name
    assert_equal Date.new(2001, 3, 14), state.date_of_birth
    assert_equal Date.new(2025, 8, 12), state.diagnosed_on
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

    assert_redirected_to onboarding_path(step: "diagnosed")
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

  test "the connect step refuses to continue with no address" do
    patch onboarding_path(step: "connect"), params: { onboarding: { nightscout_url: "" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /Paste the address/
  end

  test "a nightscout instance that says the secret is wrong is reported inline" do
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json}).to_return(status: 401)

    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "nope" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /secret is wrong/
  end

  test "a working nightscout instance moves on to the questions" do
    stub_nightscout

    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret" } }

    assert_redirected_to onboarding_path(step: "name")

    assert_equal "https://mia-cgm.example.com",
                 Onboarding::State.load(session).nightscout_url
  end

  # Sidecar's Nightscout is the source, so "how far back" is asked where the
  # source is named. Two weeks is lit before anyone taps, there is no
  # "Nothing", and the chip travels with the credentials on Continue.
  test "the Sidecar connect step asks how much history to bring, two weeks lit" do
    get onboarding_path(step: "connect")

    assert_select ".onboard__pills input[name='onboarding[import_range]']", count: 3
    assert_select "#range-2w[checked]", count: 1
    assert_select "#range-none", count: 0
    assert_select "label[for=range-all]", text: "Everything I have"
    assert_select "span", text: /we delete these two/, count: 0
  end

  test "the Sidecar history chip is kept with the address, and no 'none' sneaks in" do
    stub_nightscout

    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret",
                                  import_range: "all" } }

    assert_redirected_to onboarding_path(step: "name")
    assert_equal "all", Onboarding::State.load(session).import_range

    get onboarding_path(step: "connect")
    assert_select "#range-all[checked]", count: 1

    patch onboarding_path(step: "connect"),
          params: { onboarding: { import_range: "none" }, action_name: "stay" }
    assert_nil Onboarding::State.load(session).import_range
  end

  test "the passkey step is unreachable before there is a name" do
    get onboarding_path(step: "account")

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

  test "a passkey the authenticator did not verify does not finish the wizard" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }

    post options_passkeys_path
    credential = fake_authenticator.create(challenge: response.parsed_body["challenge"], user_verified: false)
    patch onboarding_path(step: "account"),
          params: { action_name: "create", credential: credential.to_json }

    assert_response :unprocessable_entity
    assert_equal 0, User.count
  end

  # The server only accepts passkeys made at APP_ORIGIN. A browser on any
  # other address (a tailnet name while the server still thought localhost)
  # gets a refusal that names the cause, not one that suggests trying again.
  test "a passkey made at another address is refused by name" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }

    post options_passkeys_path
    elsewhere = WebAuthn::FakeClient.new("https://elsewhere.example")
    credential = elsewhere.create(challenge: response.parsed_body["challenge"])
    patch onboarding_path(step: "account"),
          params: { action_name: "create", credential: credential.to_json }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /different address than the one in your browser/
    assert_equal 0, User.count
  end

  test "creating an account without a passkey creates nothing" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }

    patch onboarding_path(step: "done"), params: { action_name: "create", credential: "" }

    assert_response :unprocessable_entity
    assert_equal 0, User.count
  end

  # ---- the clock, asked on the units screen (SPEC §8.1, §4.9) ------------

  def clock_pressed = css_select(".choice[name='onboarding[clock]'][aria-pressed=true]").sole["value"]
  def units_pressed = css_select(".choice[name='onboarding[units]'][aria-pressed=true]").sole["value"]

  test "the units screen starts with the clock the timezone suggests" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: "Europe/Oslo" } }

    get onboarding_path(step: "units")

    assert_equal "24h", clock_pressed
    assert_select ".choice[value='12h'] span", text: "1:30 pm"
    assert_select ".choice[value='24h'] span", text: "13:30"
    assert_select ".choice[value='24h'] span", text: "24-hour clock"
  end

  test "pressing a clock keeps the units, and pressing a unit keeps the clock" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: "Europe/Oslo" } }
    patch onboarding_path(step: "units"), params: { onboarding: { units: "mgdl" }, action_name: "stay" }

    patch onboarding_path(step: "units"), params: { onboarding: { clock: "12h" }, action_name: "stay" }
    follow_redirect!
    assert_equal "12h", clock_pressed
    assert_equal "mgdl", units_pressed

    patch onboarding_path(step: "units"), params: { onboarding: { units: "mmol" }, action_name: "stay" }
    follow_redirect!
    assert_equal "12h", clock_pressed
    assert_equal "mmol", units_pressed
  end

  test "going back to the name and forward again keeps the clock that was pressed" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: "Europe/Oslo" } }
    patch onboarding_path(step: "units"), params: { onboarding: { clock: "12h" }, action_name: "stay" }

    patch onboarding_path(step: "units"), params: { action_name: "back" }
    assert_redirected_to onboarding_path(step: "diagnosed")
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: "Europe/Oslo" } }

    get onboarding_path(step: "units")
    assert_equal "12h", clock_pressed
  end

  # Continue posts an empty form, and stores whatever was showing pressed.
  test "continuing without a press keeps the clock that was shown" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: "UTC" } }

    patch onboarding_path(step: "units")

    assert_redirected_to onboarding_path(step: "target")
    assert_equal "12h", Onboarding::State.load(session).clock
  end

  # Nightscout's zone is the only one a Sidecar path has had, when the browser
  # posted none.
  test "a Sidecar path with only Nightscout's timezone is offered its clock" do
    walk_to_the_questions(mode: "sidecar")
    stub_nightscout
    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret" } }
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }

    get onboarding_path(step: "units")

    assert_equal "Europe/Oslo", Onboarding::State.load(session).nightscout_timezone
    assert_equal "24h", clock_pressed
  end

  # The Create button posts the timezone again, after the units screen. The
  # account gets the clock that was pressed, not a guess made again from it.
  test "the account is created with the clock that was pressed" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }
    get onboarding_path(step: "connect")
    patch onboarding_path(step: "connect")
    patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "no" } }
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: "Europe/Oslo" } }
    patch onboarding_path(step: "units"), params: { onboarding: { clock: "12h" }, action_name: "stay" }
    patch onboarding_path(step: "units")

    patch onboarding_path(step: "account"),
          params: { action_name: "create", credential: created_credential.to_json,
                    onboarding: { timezone: "Europe/Oslo" } }

    assert_equal "12h", User.sole_user.clock
    assert_equal "Europe/Oslo", User.sole_user.timezone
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

  # A current phone JPEG is commonly 5-15 MB, so the old five-megabyte wall
  # refused an ordinary photo. The ceiling that is left guards the disk against
  # someone filling it, which is a different question.
  test "a photo larger than the old five-megabyte wall is accepted" do
    walk_to_the_questions

    big = Tempfile.new([ "big", ".png" ], binmode: true)
    big.write(File.binread(Rails.root.join("app/assets/images/icon-192.png")))
    big.write("\0" * 6.megabytes)
    big.flush

    assert_difference "ActiveStorage::Blob.count", 1 do
      patch onboarding_path(step: "photo"),
            params: { action_name: "stay",
                      onboarding: { photo: Rack::Test::UploadedFile.new(big.path, "image/png") } }
    end

    assert_redirected_to onboarding_path(step: "photo")
  ensure
    big&.close!
  end

  # The ceiling is still a ceiling: the open pre-account window is not a way to
  # fill a small VPS's disk (SPEC §6.5).
  test "a photo past the ceiling is still refused" do
    walk_to_the_questions

    huge = Tempfile.new([ "huge", ".png" ], binmode: true)
    huge.write("\0" * (Avatar::MAX_UPLOAD_BYTES + 1))
    huge.flush

    assert_no_difference "ActiveStorage::Blob.count" do
      patch onboarding_path(step: "photo"),
            params: { action_name: "stay",
                      onboarding: { photo: Rack::Test::UploadedFile.new(huge.path, "image/png") } }
    end

    assert_response :unprocessable_entity
    assert_match(/larger than 25 MB/, response.body)
  ensure
    huge&.close!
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

  # The ring travels from where the step before left it rather than appearing
  # at its new length. The attribute holds the **destination** — right for a
  # browser that runs nothing — and the travel is a scripted keyframe, whose
  # first frame applies before the next paint. SVG's own `<animate>` had to
  # start after one, which painted the finished ring and then yanked it back
  # (§8.1).
  test "the progress ring is told where it is coming from" do
    get onboarding_path(step: "dob")
    get onboarding_path(step: "units")

    assert_select ".berry-ring circle[stroke-dasharray=?]", "130.5 169.6"
    assert_select ".berry-ring circle[data-controller=?]", "ring"
    assert_select ".berry-ring circle[data-ring-from-value=?]", "104.4"
    assert_select ".berry-ring circle[data-ring-to-value=?]", "130.5"
    assert_no_match(/<animate/, response.body, "no SMIL: it cannot help but flinch")
  end

  # Nowhere to travel from: a step opened cold, and a step that answers in
  # place. The ring used to replay its journey on every render, so pressing
  # something that stays put walked it backwards and filled it again for
  # nothing (a user report).
  test "the ring stays put where nothing has moved" do
    get onboarding_path(step: "treatment")
    assert_select ".berry-ring circle[data-controller]", false, "opened cold"

    get onboarding_path(step: "units")
    get onboarding_path(step: "units")
    assert_select ".berry-ring circle[data-controller]", false, "the same step again"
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
    %w[photo dob diagnosed units target].each do |step|
      get onboarding_path(step: step)

      assert_select "form.button_to button", text: "Back", count: 1, message: step
    end
  end

  # Two ways backwards on one screen is one too many (user report: "here we have
  # both back button and the other one"). Connect carries its own way out, in
  # its own words — it does not go back, it switches mode and stays — and it
  # is drawn in the slot Back would have used, on the row with Continue
  # ("put it where the back button was"). Neither variant is left with none.
  # The connect step must never name an app the wizard has just refused. The
  # tap is remembered — the aid step's infobox says which one, and the account
  # records what the person told us they use — but "Connect AndroidAPS." over
  # AndroidAPS's own instructions contradicts the card that greyed it two
  # steps earlier. It was reached in testing from the Nightscout step, whose way
  # out puts you into Default mode with whatever app the session remembers.
  test "an unsupported app is never the app the connect step names" do
    skip "no app is unsupported today; the mechanism waits for the next one" if Onboarding::UNSUPPORTED_APPS.empty?
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }

    Onboarding::UNSUPPORTED_APPS.each do |app|
      patch onboarding_path(step: "aid"),
            params: { onboarding: { aid_app: app }, action_name: "stay" }
      patch onboarding_path(step: "connect"),
            params: { onboarding: { source_mode: "default" }, action_name: "stay" }
      follow_redirect!

      assert_select "h1", text: "Connect your AID app."
      assert_select "p", text: /Point your AID app|Paste the address/
      assert_no_match(/Connect #{User::AID_LABELS.fetch(app)}/, response.body)
      assert_equal app, Onboarding::State.load(session).aid_app, "the tap is still remembered"
    end
  end

  test "the app a person can be invited through is named in full" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }
    follow_redirect!

    assert_select "h1", text: "Connect Trio."
  end

  # The Nightscout step's way out asks the question again rather than
  # switching mode where it stands (user report: "its fine to generically push the
  # user to Which AID app do you use right now?"). What was typed for Nightscout
  # goes with it — `Completion` builds a connection from a URL alone, so an
  # abandoned address would otherwise follow someone into an account they
  # meant to point their AID at.
  test "the Nightscout step's way out asks which app again, and drops what was typed" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "https://mine.example.com",
                                  nightscout_secret: "hunter2", import_range: "all" }, action_name: "stay" }
    assert_equal "https://mine.example.com", Onboarding::State.load(session).nightscout_url

    patch onboarding_path(step: "connect"), params: { action_name: "pick_aid" }

    assert_redirected_to onboarding_path(step: "aid")
    state = Onboarding::State.load(session)
    assert_nil state.source_mode, "the mode is a fresh question again"
    assert_nil state.nightscout_url
    assert_nil state.nightscout_secret
    assert_nil state.import_range, "how far back was an answer about that Nightscout"

    follow_redirect!
    assert_select "h1", text: "Which AID app do you use right now?"
  end

  test "connect has one way out, in the footer where Back would be" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    get onboarding_path(step: "connect")

    assert_select "button", text: "Back", count: 0
    assert_select ".onboard__foot button",
                  text: "Connect AID straight to Diaberry instead", count: 1

    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }
    get onboarding_path(step: "connect")

    assert_select "button", text: "Back", count: 0
    assert_select ".onboard__foot button",
                  text: "I already use Nightscout and want to try Diaberry alongside it",
                  count: 1
  end

  test "the first question has nothing to go back to" do
    get onboarding_path(step: "treatment")

    assert_select "button", text: "Back", count: 0
  end

  # Asked for, not demanded: a report prints "Not given" where it is missing
  # (user report: "not everyone will add their data there").
  test "the date of birth offers Skip, and Continue with nothing typed moves on" do
    get onboarding_path(step: "dob")
    assert_select "button", text: "Skip for now"

    patch onboarding_path(step: "dob"), params: { onboarding: { dob_day: "", dob_month: "",
                                                                dob_year: "" } }

    assert_redirected_to onboarding_path(step: "diagnosed")
  end

  test "a date of birth carries the wizard on" do
    patch onboarding_path(step: "dob"),
          params: { onboarding: { dob_day: "14", dob_month: "3", dob_year: "2001" } }

    assert_redirected_to onboarding_path(step: "diagnosed")
  end

  test "the questions read the way we want them to" do
    get onboarding_path(step: "dob")
    assert_select "p", text: "We will put it on your clinic reports, so you do not have to remember it next time."

    get onboarding_path(step: "diagnosed")
    assert_select "h1", text: "When were you diagnosed?"
    assert_select "p", text: "We will put it on your clinic reports too. A rough date is fine."

    get onboarding_path(step: "units")
    assert_select "h1", text: "How do you read your sugar?"
  end
  # Plenty of people do not know the day, so this one can be walked past - and
  # a date that will not parse is still refused rather than swallowed.
  test "the diagnosed step can be skipped, and refuses a date that is not one" do
    get onboarding_path(step: "diagnosed")
    assert_select "input[name=?]", "onboarding[dx_day]"

    patch onboarding_path(step: "diagnosed")
    assert_redirected_to onboarding_path(step: "units"), "empty is allowed"

    patch onboarding_path(step: "diagnosed"),
          params: { onboarding: { dx_day: "31", dx_month: "2", dx_year: "2025" } }
    assert_response :unprocessable_entity
    assert_select ".notice--alert"

    patch onboarding_path(step: "diagnosed"),
          params: { onboarding: { dx_day: "12", dx_month: "8", dx_year: "2025" } }
    assert_redirected_to onboarding_path(step: "units")
  end

  test "a refused step says what it is waiting for" do
    patch onboarding_path(step: "name"), params: { onboarding: { name: "" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /A name/
  end

  # ---- the new path (SPEC §8.1) ----------------------------------------

  test "pens is a dead end that promises nothing, links nowhere and has a way back" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "mdi" } }

    assert_redirected_to onboarding_path(step: "mdi")
    follow_redirect!

    assert_select "h1", text: "Diaberry does not support pens."
    assert_select "p", text: /Pens are not supported and are not planned\./
    assert_select "a[href^=http]", count: 0, message: "no link out of the app: no waitlist, no outside form"
    assert_select "input[type=email]", count: 0, message: "it asks for no address"
    assert_no_match(/waitlist|\byet\b|might come|in the future|leave your email/i, response.body,
                    "the step promises nothing about pens")
    assert_not_respond_to Diaberry, :pens_waitlist_url
    assert_select "button", text: "Continue", count: 0, message: "there is nowhere to continue to"

    patch onboarding_path(step: "mdi"), params: { action_name: "back" }
    assert_redirected_to onboarding_path(step: "treatment")
  end

  test "picking an AID takes the Default path" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }

    assert_redirected_to onboarding_path(step: "connect")
    state = Onboarding::State.load(session)
    assert_equal "default", state.source_mode
    assert_equal "trio", state.aid_app
    assert_includes state.visible_steps, "nsq"
  end

  test "the test-drive link takes the Sidecar path" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }

    assert_redirected_to onboarding_path(step: "connect")
    assert_not_includes Onboarding::State.load(session).visible_steps, "nsq"
  end

  # An app on that list is not supported yet, so it says so rather than
  # letting someone find out after they have finished (§8.1 item 5).
  test "an unsupported app is greyed and shows the infobox without advancing" do
    skip "no app is unsupported today; the mechanism waits for the next one" if Onboarding::UNSUPPORTED_APPS.empty?
    Onboarding::UNSUPPORTED_APPS.each do |app|
      patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }

      # The card posts `stay`, which is what keeps it on the step.
      patch onboarding_path(step: "aid"),
            params: { onboarding: { aid_app: app }, action_name: "stay" }
      assert_redirected_to onboarding_path(step: "aid"), "#{app} did not stay put"
      follow_redirect!

      assert_select ".onboard__infobox",
                    text: /on the side with Nightscout .* once #{User::AID_LABELS.fetch(app)} is supported/
      assert_nil Onboarding::State.load(session).source_mode
    end
  end

  # Which apps are on that list is a decision, not a law, so the test says
  # today's answer out loud. The list is empty and kept: the next app goes on
  # it. Changing the list is meant to be a deliberate two-line change rather
  # than something that slips through.
  test "every app is one anyone is invited through today" do
    assert_equal %w[], Onboarding::UNSUPPORTED_APPS
    assert_equal %w[trio loop androidaps], User::AID_APPS - Onboarding::UNSUPPORTED_APPS
  end

  # AndroidAPS has no upload switch either, and three settings to get right.
  test "the connect step tells an AndroidAPS user where, and to turn websockets off" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "androidaps" } }
    get onboarding_path(step: "connect")

    assert_select "h1", text: "Connect AndroidAPS."
    assert_match(%r{Config Builder / Synchronization / NSClientV3}, response.body)
    assert_match(/Nightscout access token/, response.body)
    assert_match(/Connect to websockets off/, response.body)
  end

  # Loop has no upload switch, so the sentence the connect step and the setup
  # screen end with must not tell a Loop user to find one.
  test "the connect step tells a Loop user to press Login, not to find a switch" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "loop" } }
    get onboarding_path(step: "connect")

    assert_select "h1", text: "Connect Loop."
    assert_match(%r{Add Service / Nightscout}, response.body)
    assert_match(/press Login/, response.body)
    assert_no_match(/turn Upload on/, response.body)
  end

  test "every unsupported app is greyed, and the supported ones are not" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    get onboarding_path(step: "aid")

    assert_select ".choice--muted", Onboarding::UNSUPPORTED_APPS.length
    Onboarding::UNSUPPORTED_APPS.each do |app|
      assert_select ".choice--muted .choice__title", text: User::AID_LABELS.fetch(app)
    end
    (User::AID_APPS - Onboarding::UNSUPPORTED_APPS).each do |app|
      assert_select ".choice:not(.choice--muted) .choice__title",
                    text: User::AID_LABELS.fetch(app)
    end
  end

  test "nsq yes advances, no reveals the start-from-today panel" do
    walk_to_the_questions(mode: "default")

    patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "no" }, action_name: "stay" }
    follow_redirect!

    assert_select ".onboard__infobox-title", text: "Then we start from today."
    assert_select ".onboard__infobox .meta",
                  text: "Trio sends a reading every few minutes, so your Diaberry begins filling the moment you walk in."

    patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "yes" } }
    assert_redirected_to onboarding_path(step: "import")
  end

  test "import needs a range, and credentials unless nothing" do
    walk_to_the_questions(mode: "default")
    patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "yes" } }

    patch onboarding_path(step: "import")
    assert_response :unprocessable_entity

    patch onboarding_path(step: "import"), params: { onboarding: { import_range: "none" } }
    assert_redirected_to onboarding_path(step: "name")

    patch onboarding_path(step: "import"),
          params: { onboarding: { import_range: "3m" }, action_name: "stay" }
    follow_redirect!
    assert_select "input[name=?]", "onboarding[nightscout_url]"
    assert_select ".meta", text: "When the import finishes we delete these two from Diaberry. We only need them to fetch your history."

    # A range is lit and the fields are empty: the refusal names the fields,
    # not the range.
    patch onboarding_path(step: "import"), params: { onboarding: { import_range: "3m" } }
    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: "Paste the address and password of your Nightscout site."
  end

  # The chips post themselves through `auto-submit`, and Continue posts the
  # form after them through the button's `form` attribute. Two forms with that
  # id, or chips with no controller to hear them, and the step cannot be left
  # (user report: "i cannot select none of the options so im stuck").
  test "the import step wires its chips to a controller and gives Continue one form" do
    walk_to_the_questions(mode: "default")
    patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "yes" } }

    get onboarding_path(step: "import")
    assert_select "form[data-controller=auto-submit] input[type=radio][data-action='change->auto-submit#submit']", count: 4
    assert_select "form#onboarding-step", count: 1
    assert_select "input[type=submit][form=onboarding-step][value=Continue]"

    patch onboarding_path(step: "import"),
          params: { onboarding: { import_range: "all" }, action_name: "stay" }
    follow_redirect!
    assert_select "form#onboarding-step", count: 1
    assert_select "form#onboarding-step input[name=?]", "onboarding[nightscout_url]"
    assert_select "label.chip--on", text: "Everything I have"
  end

  test "import probes the Nightscout and reports a refusal in place" do
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json}).to_return(status: 401)
    walk_to_the_questions(mode: "default")
    patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "yes" } }

    patch onboarding_path(step: "import"),
          params: { onboarding: { import_range: "3m", nightscout_url: "mia-cgm.example.com",
                                  nightscout_secret: "nope" } }

    assert_response :unprocessable_entity
    assert_select ".notice--alert", text: /secret is wrong/
  end

  test "the account step has no Back" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }

    get onboarding_path(step: "account")

    assert_select "h1", text: "One last thing: a way back in."
    assert_select "button", text: "Back", count: 0
  end

  # SPEC §8.1 item 15: the one place anyone is asked to confirm it, and it is
  # the account step's own button that confirms.
  test "the account step says under its button that Diaberry is not a medical device" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }

    get onboarding_path(step: "account")

    assert_select ".onboard__card > .onboard__foot + .onboard__fineprint", text: I18n.t("notices.setup")
    assert_match(/not a medical device/, response.body)
  end

  # SPEC §8.1 item 15: one column on one left edge. The three reasons are a list,
  # and the card says so, so that the button is the card's width on this step
  # and no other.
  test "the account step is a ticked list of three reasons, in a card that is marked as the account's" do
    walk_to_the_questions
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia" } }

    get onboarding_path(step: "account")

    assert_select ".onboard__card.onboard__card--account .tint-panel ul.onboard__points li", count: 3
    assert_select ".onboard__points li svg.onboard__tick", count: 3
    assert_select ".onboard__card--account .onboard__foot .pill", text: "Create account with a passkey"

    get onboarding_path(step: "name")
    assert_select ".onboard__card--account", count: 0
  end

  test "no other step carries the line" do
    walk_to_the_questions

    get onboarding_path(step: "name")

    assert_select ".onboard__fineprint", count: 0
    assert_select ".about-notice", count: 0
  end

  # ---- the connect step (SPEC §8.1) ------------------------------------

  test "the connect step mints one pending credential and shows its password once per session" do
    walk_to_the_questions(mode: "default")

    get onboarding_path(step: "connect")
    first = css_select(".connect-field__value").map(&:text)

    get onboarding_path(step: "connect")

    assert_equal 1, UploadCredential.count
    assert_equal first, css_select(".connect-field__value").map(&:text)
    assert_predicate UploadCredential.sole, :pending?
    assert_select ".connect-field__label", text: "Address"
    assert_select ".connect-field__label", text: "Password"
  end

  test "the first-reading frame flips when an upload lands" do
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")

    get first_reading_onboarding_path
    assert_select "span", text: /Waiting for the first reading\./

    UploadCredential.sole.saw_upload!(device: "Trio")
    get first_reading_onboarding_path

    assert_select "span", text: "Your first reading is in."
  end

  # The other-device panel is **shut** until it is asked for, and when it opens
  # it takes the place of the address and the password rather than stacking
  # under them. It was permanently
  # open, because the reveal link was minted on every view of the step and the
  # view drew the panel whenever a link existed — so the toggle that opens it
  # was never rendered at all (user report: "expanded by default with strange
  # buttons there i think we designed it differently").
  test "the other-device panel is shut until it is asked for" do
    walk_to_the_questions(mode: "default")

    get onboarding_path(step: "connect")

    assert_select ".connect-field__label", text: "Address"
    assert_select "turbo-frame#first-reading"
    assert_select ".selflink", false
    assert_select "a", text: "Set it up from another device"
    assert_nil RevealLink.find_by(kind: "upload_setup"), "nothing is minted until it is wanted"
  end

  test "the panel takes the place of the credentials while it is open" do
    walk_to_the_questions(mode: "default")

    get onboarding_path(step: "connect", self: "qr")

    assert_select ".selflink"
    assert_select ".connect-field__label", false, "the credentials step aside"
    assert_select "turbo-frame#first-reading", false, "and so does the waiting line"
    assert_select "a", text: "Hide this"
  end

  test "the self-link and the QR carry the same URL" do
    walk_to_the_questions(mode: "default")

    get onboarding_path(step: "connect", self: "qr")

    link = RevealLink.find_by(kind: "upload_setup")
    assert link.present?
    assert_select "svg.connect-qr[aria-label=?]", "A QR code that sets up Trio"
    assert_select ".connect-field__value", text: link.url.sub(%r{\Ahttps?://}, "")
    assert_equal session[:upload_password], link.secret
  end

  test "a wizard restarted from welcome destroys the pending credential and the rows it let in" do
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")
    assert_equal 1, UploadCredential.count

    day = Date.current
    GlucoseReading.import([ { measured_at: Time.current, value_mgdl: 120, day: day,
                              source_uid: "early" } ])

    patch onboarding_path(step: "welcome")

    assert_equal 0, UploadCredential.count
    assert_equal 0, GlucoseReading.count, "nothing else could have written them"
  end

  # Trio said *connected* on the connect step, and then the person tried
  # Diaberry alongside Nightscout instead. The pending row used to outlive the
  # switch, and once the account existed the door refused it for ever while
  # the profile could neither show nor replace it (2026-09-10).
  test "going Sidecar after the connect step takes the pending credential and its rows with it" do
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")
    password = session[:upload_password]
    post "/api/v1/treatments.json",
         params: { "eventType" => "Note", "enteredBy" => "Trio", "notes" => "Trio connected" }.to_json,
         headers: { "HTTP_API_SECRET" => Digest::SHA1.hexdigest(password), "CONTENT_TYPE" => "application/json" }
    assert_response :success
    assert_equal 1, Treatment.count

    patch onboarding_path(step: "connect"),
          params: { onboarding: { source_mode: "sidecar" }, action_name: "stay" }

    assert_equal 0, UploadCredential.count
    assert_equal 0, Treatment.count, "nothing else could have written it"
    assert_nil session[:upload_password]
    assert_nil Onboarding::State.load(session).upload_credential_id
  end

  test "coming back to Default after a Sidecar detour mints a fresh credential" do
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")
    first = session[:upload_password]

    patch onboarding_path(step: "connect"),
          params: { onboarding: { source_mode: "sidecar" }, action_name: "stay" }
    patch onboarding_path(step: "connect"),
          params: { onboarding: { source_mode: "default" }, action_name: "stay" }
    get onboarding_path(step: "connect")

    assert_equal 1, UploadCredential.count
    assert_not_equal first, session[:upload_password]
    assert_select ".connect-field__value", text: session[:upload_password]
  end

  # The phone connected from one browser's connect step, and the laptop opened
  # the same step afterwards. Minting again destroyed the row the phone was
  # already uploading with.
  test "a second session on the connect step keeps a credential the phone is already using" do
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")
    password = session[:upload_password]
    UploadCredential.sole.saw_upload!(device: "Trio")

    reset!
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")

    assert_equal 1, UploadCredential.count
    assert_nil session[:upload_password]
    assert_equal UploadCredential.sole.id, Onboarding::State.load(session).upload_credential_id
    assert_select ".connect-field__value", text: "Already in Trio, and uploading."
    assert_select "a", text: "Set it up from another device", count: 0
    assert UploadCredential.authenticate(Digest::SHA1.hexdigest(password)).present?,
           "the phone's password still opens the door"
  end

  test "a second session replaces a credential no phone has used yet" do
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")
    first = session[:upload_password]

    reset!
    walk_to_the_questions(mode: "default")
    get onboarding_path(step: "connect")

    assert_equal 1, UploadCredential.count
    assert_not_equal first, session[:upload_password]
  end

  test "switching branches on the connect step keeps the typed values" do
    walk_to_the_questions

    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "s" },
                    action_name: "stay" }
    patch onboarding_path(step: "connect"),
          params: { onboarding: { source_mode: "default" }, action_name: "stay" }

    state = Onboarding::State.load(session)
    assert_equal "default", state.source_mode
    assert_equal "mia-cgm.example.com", state.nightscout_url
  end

  # ---- the setup screen (SPEC §8.1) ------------------------------------

  test "a new password from the setup screen ends the setup and shows it on the profile" do
    finish_the_wizard
    old = UploadCredential.sole.sha1_form_digest

    post new_password_onboarding_path

    assert_redirected_to profile_path(manage: 1)
    assert_not_nil User.sole_user.setup_finished_at
    assert_not_equal old, UploadCredential.sole.reload.sha1_form_digest
    assert_not_predicate UploadCredential.sole, :pending?
    follow_redirect!
    assert_select ".source-field__note", text: /This is a new password/
  end

  test "the setup step is reachable only while setup_finished_at is nil" do
    user = finish_the_wizard

    get onboarding_path(step: "setup")
    assert_response :success

    post enter_onboarding_path
    assert_redirected_to root_path
    assert_not_nil user.reload.setup_finished_at

    get onboarding_path(step: "setup")
    assert_redirected_to root_path, "the first session is over"
  end

  # Every step of the wizard is still in the browser's history the moment the
  # account exists, and Back walks into one. A signed-in person met a routing
  # error there; they now land where they already are.
  test "Back into the wizard after signing up lands on the diary, not an error" do
    finish_the_wizard
    post enter_onboarding_path

    %w[account name target connect welcome].each do |step|
      get onboarding_path(step: step)
      assert_redirected_to root_path, "Back to the #{step} step should go home"
    end
  end

  # The other side of that door: what a stranger learns is still nothing.
  test "a signed-out visitor still gets nothing once an account exists" do
    finish_the_wizard
    post enter_onboarding_path
    delete session_path

    get onboarding_path(step: "account")
    assert_response :not_found
  end

  test "Enter Diaberry finishes setup and lands on the diary" do
    finish_the_wizard

    post enter_onboarding_path
    follow_redirect!

    assert_response :success
    assert_select ".tabs a[aria-current=page]", text: "Diary"
  end

  test "I turned it on restarts the ten-minute clock" do
    user = finish_the_wizard
    user.update!(created_at: 20.minutes.ago)

    get setup_progress_onboarding_path
    assert_select "h1", text: "Trio has not sent us anything yet."

    post recheck_onboarding_path
    follow_redirect!
    get setup_progress_onboarding_path

    assert_select "h1", text: "Still waiting on Trio."
    assert_nil user.reload.setup_finished_at
  end

  test "Go in without history destroys the connection" do
    user = finish_the_wizard(import: true)
    assert user.nightscout_connection.present?

    post enter_onboarding_path, params: { without_history: 1 }

    assert_redirected_to root_path
    assert_nil user.reload.nightscout_connection
    assert_not_nil user.setup_finished_at
  end


  # The setup screen is the person's own Diary assembling itself (SPEC §8.1):
  # a grid of days, a steady title, one sentence, and buttons only when
  # something has stopped.
  test "with nothing to import the setup block is this week: today waits, the days before it are outside" do
    finish_the_wizard

    get setup_progress_onboarding_path

    days = ((Time.current.to_date.wday + 6) % 7) + 1
    assert_select ".setup__weekday", 7
    assert_select ".setup-tile[data-day]", days
    assert_select ".setup-tile[data-state=waiting].setup-tile--today", 1
    assert_select ".setup-tile[data-state=out]", days - 1
    assert_select ".setup[data-setup-state=waiting][data-setup-pulse=true][data-setup-stalled=false]"
    assert_select "h1.setup__title", text: "Still waiting on Trio."
    assert_select ".setup__sub", text: "The first reading usually lands within ten minutes. Nothing is lost by going in."
    assert_select ".setup__foot button", text: "Enter Diaberry"
    assert_select "[style]", count: 0
  end

  test "with an import coming the setup block is the last two weeks, every day waiting, under the steady title" do
    finish_the_wizard(import: true)

    get setup_progress_onboarding_path

    assert_select ".setup-tile[data-day]", 14
    assert_select ".setup-tile[data-state=waiting]", 14
    assert_select ".setup-tile--today", 1
    assert_select ".setup[data-setup-state=ok][data-setup-pulse=true][data-setup-stalled=false][data-setup-enter=false]"
    assert_select "h1.setup__title", text: "Setting up your Diaberry"
    assert_select "h1.setup__title .setup__dots[aria-hidden=true]", 1
    # What a screen reader gets: the words, said once, in a polite live region;
    # the days are decoration (they are drawn from what the account holds, and
    # the sentence says what is happening), and there is nothing in them to tab to.
    assert_select ".setup__words[role=status] h1.setup__title", 1
    assert_select ".setup__grid[aria-hidden=true]", 1
    assert_select ".setup__grid a, .setup__grid button, .setup__grid [tabindex]", count: 0
    assert_select ".setup__sub", text: "Saying hello to Trio."
    assert_select ".setup__foot", count: 0
  end

  test "a running import shows the days it has reached, and the rest still to come" do
    finish_the_wizard(import: true)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 7, target: 90, updated_at: Time.current })

    get setup_progress_onboarding_path

    assert_select ".setup[data-setup-stalled=false][data-setup-pulse=true]"
    assert_select ".setup-tile[data-state=empty]", 7
    assert_select ".setup-tile[data-state=waiting]", 7
  end

  test "a stalled setup block stands still, and its sentence is the instruction" do
    user = finish_the_wizard
    user.update!(created_at: 20.minutes.ago)

    get setup_progress_onboarding_path

    assert_select ".setup[data-setup-state=no-source][data-setup-stalled=true][data-setup-pulse=false]"
    assert_select "h1.setup__title", text: "Trio has not sent us anything yet."
    assert_select ".setup__sub", text: %r{Settings / Services / Nightscout, then turn on Allow Uploads and Upload Glucose}
    assert_select ".setup__dots", count: 0
    assert_select "a, button", text: "I turned it on"
    assert_select "a, button", text: "Set this up later"
    assert_select ".setup__note", count: 0, message: "a title, one sentence, buttons: never a third text"
  end

  test "a failed import stands still, says why in one sentence, and offers both ways on" do
    finish_the_wizard(import: true)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "failed", days: 0, target: 90, error: "nope" })

    get setup_progress_onboarding_path

    assert_select ".setup[data-setup-state=nightscout-failed][data-setup-stalled=true]"
    assert_select "h1", text: "We could not reach your Nightscout."
    assert_select ".setup__sub", text: "Check the address and password, or go in now and add your history later."
    assert_select ".setup__foot a", text: "Check the address"
    assert_select ".setup__foot button", text: "Go in without history"
    assert_select ".setup__foot [data-turbo-frame=_top]", 2, "both buttons leave the frame"
  end

  test "a walk waiting to try again stands still and says so in one sentence, without calling it a failure" do
    finish_the_wizard(import: true)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "waiting", days: 0, target: 90, error: "nope", updated_at: Time.current,
                        resume_at: 5.minutes.from_now })

    get setup_progress_onboarding_path

    assert_select ".setup[data-setup-state=import-paused][data-setup-stalled=true]"
    assert_select "h1", text: "Your Nightscout is not answering."
    assert_select ".setup__sub", text: "Diaberry will try again on its own. Go in now and your history will appear as it lands."
    assert_select ".setup__foot button", text: "Enter Diaberry"
    assert_select ".setup__foot form[action=?] button", try_now_nightscout_connection_path, text: "Try now"
    assert_select ".setup__note", count: 0, message: "a title, one sentence, buttons: never a third text"
    assert_no_match(/could not reach/i, response.body)
  end

  test "when the door is open the frame says so, carries its ending, and stops the poll" do
    user = finish_the_wizard(import: true)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 14, target: 90, updated_at: Time.current })

    get setup_progress_onboarding_path

    assert_select ".setup[data-setup-enter=true][data-setup-pulse=false][data-setup-ending-title=?][data-setup-ending-sub=?]",
                  "Your Diaberry is ready.", "Your older months keep arriving behind you."
    assert_select "[data-poll-stop]", 1
    assert_select ".setup-tile[data-state=waiting]", count: 0, message: "no ghost is left for a celebration to play over"
    assert_not_nil user.reload.setup_finished_at, "the server finishes the setup, not the browser"
  end

  test "an open door with nothing to add says only that it is ready" do
    finish_the_wizard(import: true)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 14, target: 14, updated_at: Time.current })

    get setup_progress_onboarding_path

    assert_select ".setup[data-setup-ending-title=?]", "Your Diaberry is ready."
    assert_select ".setup[data-setup-ending-sub]", count: 0
  end

  test "a line that has not changed keeps its id between polls, and a changed one gets a new one" do
    finish_the_wizard(import: true)

    get setup_progress_onboarding_path
    title = css_select("h1.setup__title").first["id"]
    sub = css_select(".setup__sub").first["id"]

    get setup_progress_onboarding_path
    assert_equal title, css_select("h1.setup__title").first["id"], "the dots keep their rhythm"
    assert_equal sub, css_select(".setup__sub").first["id"]

    UploadCredential.sole.saw_upload!(device: "Trio")
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 7, target: 14, updated_at: Time.current })
    get setup_progress_onboarding_path
    assert_equal title, css_select("h1.setup__title").first["id"], "the steady title is the same node all the way through"
    assert_not_equal sub, css_select(".setup__sub").first["id"], "a new sentence is a new node, which is what makes it fade in"

    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "failed", days: 0, target: 14, updated_at: Time.current })
    get setup_progress_onboarding_path
    assert_not_equal title, css_select("h1.setup__title").first["id"], "and so is a title that stops loading"
  end

  # One frame, on the page and in every reload, and it morphs: a replacing
  # reload put everything in it back to its first frame three seconds in (§8.1).
  # The berry is the wizard's, outside the frame, and no tile or word carries a
  # `style`: the CSP has no `unsafe-inline` (§6.2).
  test "the setup frame morphs on reload, carries no berry and no inline style" do
    finish_the_wizard

    get onboarding_path(step: "setup")
    assert_select "turbo-frame#setup-progress[refresh=morph][src=?]", setup_progress_onboarding_path, count: 1
    assert_select "turbo-frame#setup-progress .berry-mark", count: 0
    assert_select ".onboard__inner > .berry-mark", 1
    assert_select "turbo-frame#setup-progress [style]", count: 0

    get setup_progress_onboarding_path
    assert_select "turbo-frame#setup-progress[refresh=morph]", count: 1
    # A reload response carrying the frame's own src is one Turbo refuses as
    # referencing itself, and the card went blank.
    assert_select "turbo-frame#setup-progress[src]", count: 0
    assert_select "turbo-frame#setup-progress .berry-mark", count: 0
    assert_select "[style]", count: 0
  end
end

  private

  # Walks the whole Default path and signs in, stopping on the setup screen.
  def finish_the_wizard(import: false)
    stub_nightscout if import
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }
    get onboarding_path(step: "connect")
    patch onboarding_path(step: "connect")

    if import
      patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "yes" } }
      patch onboarding_path(step: "import"),
            params: { onboarding: { import_range: "3m", nightscout_url: "mia-cgm.example.com",
                                    nightscout_secret: "secret" } }
    else
      patch onboarding_path(step: "nsq"), params: { onboarding: { ns_used: "no" } }
    end

    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia Molvik" } }
    patch onboarding_path(step: "account"),
          params: { action_name: "create", credential: created_credential.to_json,
                    onboarding: { timezone: "UTC" } }
    User.sole_user
  end
