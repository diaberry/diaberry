require "test_helper"

# The time zone line on the units and clock screen (SPEC §8.1): shown, not
# asked, unless the phone and Nightscout disagree; changed through the same
# city search as the window; stored when the screen is answered, so the
# Create button posting the browser's zone again cannot undo a choice.
class OnboardingTimeZoneTest < ActionDispatch::IntegrationTest
  test "the line shows the phone's zone, and Continue keeps it" do
    walk_to_units(timezone: "Europe/Oslo")

    get onboarding_path(step: "units")
    assert_select ".onboard-zone__line", /Your time zone:\s+Oslo\s+·\s+Change/
    assert_select "#onboarding-step input[name='onboarding[home_zone]'][value='Europe/Oslo']"

    patch onboarding_path(step: "units")
    assert_equal "Europe/Oslo", Onboarding::State.load(session).home_zone
  end

  test "Change opens the city search, and a pick is what Continue stores" do
    walk_to_units(timezone: "Europe/Oslo")

    get onboarding_path(step: "units", zone_search: 1)
    assert_select "[data-controller=place-search][data-place-search-url-value*='__ZONE__']"
    assert_select "a", "Keep Oslo"

    get onboarding_path(step: "units", zone: "Asia/Tokyo", city: "Osaka")
    assert_select ".onboard-zone__line b", "Osaka"

    patch onboarding_path(step: "units"), params: { onboarding: { home_zone: "Asia/Tokyo", home_city: "Osaka" } }
    state = Onboarding::State.load(session)
    assert_equal [ "Asia/Tokyo", "Osaka" ], [ state.home_zone, state.home_city ]
  end

  # The trap the clock had: the Create button posts the browser's zone again,
  # after this screen, and must not undo what was chosen on it.
  test "the account is created in the zone the screen stored, named as picked" do
    walk_to_units(timezone: "Europe/Oslo")
    patch onboarding_path(step: "units"), params: { onboarding: { home_zone: "Asia/Tokyo", home_city: "Osaka" } }

    patch onboarding_path(step: "account"),
          params: { action_name: "create", credential: created_credential.to_json,
                    onboarding: { timezone: "Europe/Oslo" } }

    assert_equal "Asia/Tokyo", User.sole_user.timezone
    assert_equal [ [ "Asia/Tokyo", "Osaka" ] ], ZonePeriod.homes.map { [ it.zone, it.city ] }
  end

  test "a name that is not a name for the zone is not kept" do
    walk_to_units(timezone: "Europe/Oslo")
    patch onboarding_path(step: "units"), params: { onboarding: { home_zone: "Asia/Tokyo", home_city: "<b>x</b>" } }
    assert_equal "Tokyo", Onboarding::State.load(session).home_city
  end

  # Sidecar: the phone says Oslo, the Nightscout profile says New York. The
  # line becomes a question, the phone's answer pressed, and pressing a unit
  # does not answer it.
  test "phone and Nightscout disagreeing is asked, not assumed" do
    walk_to_units(timezone: "Europe/Oslo", nightscout: "America/New_York")

    get onboarding_path(step: "units")
    assert_select ".onboard-zone__question",
                  "Your phone says Oslo, your Nightscout says New York. Which is home?"
    assert_select ".choice[name='onboarding[home_zone]'][aria-pressed=true][value='Europe/Oslo']"

    patch onboarding_path(step: "units"), params: { onboarding: { units: "mgdl" }, action_name: "stay" }
    assert_nil Onboarding::State.load(session).home_zone, "a unit is not an answer"

    patch onboarding_path(step: "units"), params: { onboarding: { home_zone: "America/New_York" }, action_name: "stay" }
    assert_equal "America/New_York", Onboarding::State.load(session).home_zone
    get onboarding_path(step: "units")
    assert_select ".onboard-zone__line b", "New York"
  end

  test "the same clock under two names is not a disagreement" do
    walk_to_units(timezone: "Europe/Oslo", nightscout: "Europe/Berlin")

    get onboarding_path(step: "units")
    assert_select ".onboard-zone__question", count: 0
    assert_select ".onboard-zone__line b", "Oslo"
  end

  private

  def walk_to_units(timezone:, nightscout: nil)
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    stub_nightscout(nightscout) if nightscout
    if nightscout
      patch onboarding_path(step: "connect"),
            params: { onboarding: { nightscout_url: "mia-cgm.example.com", nightscout_secret: "secret" } }
    end
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia", timezone: timezone } }
  end

  def stub_nightscout(zone)
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json})
      .to_return(body: '{"status":"ok"}', headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/profile.json})
      .to_return(body: [ { "store" => { "D" => { "timezone" => zone } } } ].to_json, headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/entries})
      .to_return(body: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ].to_json, headers: json)
  end
end
