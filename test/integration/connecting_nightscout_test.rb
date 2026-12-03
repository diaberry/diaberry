require "test_helper"

class ConnectingNightscoutTest < ActionDispatch::IntegrationTest
  URL = "https://mia-cgm.example.com".freeze
  OTHER = "https://other-cgm.example.com".freeze

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
  end

  test "profile offers a place to connect Nightscout when there is none" do
    get profile_path

    assert_response :success
    assert_select ".section-rule span", text: "Where my data comes from"
    assert_select ".source__name", text: "Following Nightscout"
    assert_select "input[name='nightscout_connection[url]']"
    assert_select "input[type=submit][value=Connect]"
    assert_select "form[action=?]", refresh_nightscout_connection_path, count: 0
    assert_select "form[action=?]", history_nightscout_connection_path, count: 0
  end

  test "connecting runs the probe, saves, and starts the backfill" do
    stub_nightscout

    assert_enqueued_with job: BackfillJob do
      patch nightscout_connection_path,
            params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    end

    # Back into the Manage panel it was saved from (§8.8.4).
    assert_redirected_to profile_path(manage: 1)
    connection = @user.reload.nightscout_connection
    assert_equal URL, connection.url
    assert_equal "secret", connection.api_secret
    assert_equal "ok", connection.status
    assert_equal "api_secret", connection.auth_kind
    assert_equal "Europe/Oslo", connection.timezone
    assert_not connection.empty_source
  end

  test "a wrong secret is reported inline and changes nothing" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    working = @user.reload.nightscout_connection.api_secret

    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(status: 401)
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "wrong" } }

    assert_response :unprocessable_entity
    assert_select ".field-error", text: /secret is wrong/
    assert_equal working, @user.reload.nightscout_connection.api_secret
    assert_equal "ok", @user.nightscout_connection.status
  end

  test "an address that does not answer is reported inline" do
    stub_request(:get, %r{https://nope.example.com/api/v1/status.json}).to_timeout

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "nope.example.com", api_secret: "" } }

    assert_response :unprocessable_entity
    assert_select ".field-error", text: /didn't answer/
    assert_nil @user.reload.nightscout_connection
  end

  test "a blank address says so" do
    patch nightscout_connection_path, params: { nightscout_connection: { url: "", api_secret: "" } }

    assert_response :unprocessable_entity
    assert_select ".field-error", text: /Paste the address/
  end

  test "something that is not a web address is refused before any request" do
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "not a url", api_secret: "" } }

    assert_response :unprocessable_entity
    assert_not_requested :get, %r{/api/v1/status.json}
  end

  test "the stored secret is never rendered back into the page" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "hunter2secret" } }

    get profile_path

    assert_response :success
    assert_no_match(/hunter2secret/, response.body)
    assert_select "input[name='nightscout_connection[api_secret]'][placeholder=Unchanged]"
  end

  test "leaving the secret blank keeps the one already stored" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "keepme" } }

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "" } }

    assert_redirected_to profile_path(manage: 1)
    assert_equal "keepme", @user.reload.nightscout_connection.api_secret
  end

  # ---- a secret goes only to the address it was saved for ----------------
  # A blank secret field says "unchanged", which is only true of the same site:
  # sent to a different address it would hand the admin credential of the old
  # Nightscout to whoever runs the new one (SPEC §6.5).

  test "changing the address never sends the saved secret to the new one" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL, api_secret: "keepme" } }
    stub_nightscout(url: OTHER)

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: OTHER, api_secret: "" } }

    sent = requests_to("other-cgm.example.com")
    assert_not_empty sent, "the new address was never asked"
    sent.each do |request|
      assert_nil request.headers.to_h.transform_keys(&:downcase)["api-secret"], request.uri.to_s
      assert_no_match(/token=/, request.uri.query.to_s)
    end
  end

  test "an address that needs no secret connects, and the old secret is let go" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL, api_secret: "keepme" } }
    stub_nightscout(url: OTHER)

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: OTHER, api_secret: "" } }

    assert_redirected_to profile_path(manage: 1)
    connection = @user.reload.nightscout_connection
    assert_equal OTHER, connection.url
    assert_nil connection.api_secret
  end

  test "an address that asks for a secret says so, and the old one stays as it was" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL, api_secret: "keepme" } }
    stub_request(:get, %r{#{OTHER}/api/v1/status.json}).to_return(status: 401)

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: OTHER, api_secret: "" } }

    assert_response :unprocessable_entity
    assert_select ".field-error", text: /asks for a secret/
    connection = @user.reload.nightscout_connection
    assert_equal URL, connection.url
    assert_equal "keepme", connection.api_secret
  end

  test "a secret typed with the new address is the one that is used" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL, api_secret: "keepme" } }
    stub_nightscout(url: OTHER)

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: OTHER, api_secret: "fresh-one" } }

    assert_equal "fresh-one", @user.reload.nightscout_connection.api_secret
    assert requests_to("other-cgm.example.com").any? { it.headers.to_h.transform_keys(&:downcase)["api-secret"] },
           "the typed secret was not sent"
  end

  test "the same site written another way keeps its secret" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL, api_secret: "keepme" } }

    [ "#{URL}/", "mia-cgm.example.com", " #{URL}// " ].each do |written|
      patch nightscout_connection_path,
            params: { nightscout_connection: { url: written, api_secret: "" } }

      assert_equal "keepme", @user.reload.nightscout_connection.api_secret, written
    end
  end

  test "a site moved from https to http does not take its secret along" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL, api_secret: "keepme" } }
    stub_nightscout(url: URL.sub("https", "http"))

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: URL.sub("https", "http"), api_secret: "" } }

    assert requests_to("mia-cgm.example.com").select { it.uri.scheme == "http" }.none? { it.headers.to_h.transform_keys(&:downcase)["api-secret"] },
           "the secret went over plain http"
  end

  test "an instance with no readings yet says come back later" do
    stub_nightscout(entries: [])

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    # The sentence goes in the panel, not at the top of the page: the section
    # answers inside its own frame (§8.8.4).
    assert_match(/come back after 14 days/, flash[:source_note])
    assert @user.reload.nightscout_connection.empty_source
  end

  test "refresh now enqueues a sync for a working connection" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    GlucoseReading.import([ { measured_at: Time.current, value_mgdl: 120,
                              source_uid: "x", day: Current.today } ])

    assert_enqueued_with job: SyncNightscoutJob do
      post refresh_nightscout_connection_path
    end

    assert_match(/Looking for new readings/, flash[:notice])
  end

  test "refresh on an empty source walks the history again" do
    stub_nightscout(entries: [])
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    assert_enqueued_with job: BackfillJob do
      post refresh_nightscout_connection_path
    end
  end

  # Nothing after onboarding walked further back than the first import, so a
  # Sidecar account set up with two weeks kept two weeks for good (SPEC §8.8.4).
  test "the panel offers to bring older history across once a site is connected" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    get profile_path(manage: 1)

    assert_select ".source__history form[action=?]", history_nightscout_connection_path, count: 2
    assert_select ".source__history button", text: "Last 3 months"
    assert_select ".source__history button", text: "Everything I have"
  end

  test "bringing three months across enqueues a sized walk and answers in the panel" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    assert_enqueued_with job: BackfillJob, args: [ { target_days: 90 } ] do
      post history_nightscout_connection_path, params: { range: "3m", manage: 1 }
    end

    assert_redirected_to profile_path(manage: 1)
    assert_match(/last three months/, flash[:source_note])
  end

  test "everything I have asks the walk for everything" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    assert_enqueued_with job: BackfillJob, args: [ { target_days: Nightscout::Backfill::EVERYTHING } ] do
      post history_nightscout_connection_path, params: { range: "all", manage: 1 }
    end

    assert_match(/everything your Nightscout still keeps/, flash[:source_note])
  end

  test "a walk already running is not doubled, and the buttons step aside for its progress" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 7, target: 90, updated_at: Time.current })

    assert_no_enqueued_jobs only: BackfillJob do
      post history_nightscout_connection_path, params: { range: "all", manage: 1 }
    end
    assert_match(/Still bringing history across/, flash[:source_note])

    get profile_path(manage: 1)
    assert_select "span", text: /7 of 90 days so far/
    assert_select ".source__history", count: 0
  ensure
    Nightscout::Backfill.clear_progress
  end

  # A killed process leaves its line saying "running" (SPEC §5.4). Once nothing
  # has touched it for a quarter of an hour it is no walk, and the button that
  # said "still bringing history across" for six hours starts one.
  test "a walk that was killed is not still bringing history across, and the button starts it again" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 7, target: 90, updated_at: 20.minutes.ago })

    assert_enqueued_with job: BackfillJob do
      post history_nightscout_connection_path, params: { range: "all", manage: 1 }
    end
    assert_no_match(/Still bringing history across/, flash[:source_note])

    get profile_path(manage: 1)
    assert_select "span", text: /7 of 90 days so far/, count: 0
  ensure
    Nightscout::Backfill.clear_progress
  end

  # The walk is waiting to try again, which is more of the same walk, not an
  # idle one: a second would only queue behind the first and repeat its work.
  test "a walk waiting to try again is not doubled either, and the panel says what is happening" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "waiting", days: 28, target: 90, updated_at: Time.current,
                        resume_at: 5.minutes.from_now })

    assert_no_enqueued_jobs only: BackfillJob do
      post history_nightscout_connection_path, params: { range: "all", manage: 1 }
    end
    assert_match(/Still bringing history across/, flash[:source_note])

    get profile_path(manage: 1)
    assert_select "span.meta", text: /Your Nightscout did not answer.*try again on its own.*28 of 90 days/m
    assert_select ".source__history", count: 0
    assert_select "form[action=?] button", try_now_nightscout_connection_path, text: "Try now"
  ensure
    Nightscout::Backfill.clear_progress
  end

  # "Try now" (SPEC §5.4): a person who has fixed their Nightscout should not
  # have to wait out the pause, and nothing they were told to press may start
  # a second chain.
  test "Try now starts the walk at once, from where it stopped, and says so in the panel" do
    waiting_walk(target: 90, days: 28)

    assert_enqueued_with(job: BackfillJob, args: [ { target_days: 90 } ]) do
      post try_now_nightscout_connection_path, params: { manage: 1 }
    end

    assert_redirected_to profile_path(manage: 1)
    assert_match(/Trying again now/, flash[:source_note])
    assert_equal "running", Nightscout::Backfill.progress[:state]
    assert_equal 28, Nightscout::Backfill.progress[:days]
    assert_equal 0, @user.reload.nightscout_connection.consecutive_failures
  ensure
    Nightscout::Backfill.clear_progress
  end

  test "pressing Try now twice starts one walk" do
    waiting_walk(target: 90, days: 28)

    assert_enqueued_jobs 1, only: BackfillJob do
      post try_now_nightscout_connection_path, params: { manage: 1 }
      post try_now_nightscout_connection_path, params: { manage: 1 }
    end
  ensure
    Nightscout::Backfill.clear_progress
  end

  test "Try now with no walk waiting does nothing" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    clear_enqueued_jobs

    assert_no_enqueued_jobs only: BackfillJob do
      post try_now_nightscout_connection_path, params: { manage: 1 }
    end
    assert_redirected_to profile_path(manage: 1)
  end

  test "Try now from the diary or the setup screen goes back to where it was pressed" do
    waiting_walk(target: 14, days: 0)

    post try_now_nightscout_connection_path, headers: { "HTTP_REFERER" => onboarding_url }

    assert_redirected_to onboarding_url
    assert_enqueued_jobs 1, only: BackfillJob
  ensure
    Nightscout::Backfill.clear_progress
  end

  # "Refresh now" and "Check again" both enqueue a walk when the connection is
  # not ok, and a waiting walk leaves it unreachable. They would have started
  # a second chain beside the one that is waiting.
  test "Refresh now and Check again on a waiting walk are Try now, not a second chain" do
    waiting_walk(target: 90, days: 28)

    assert_enqueued_jobs 1, only: BackfillJob do
      post refresh_nightscout_connection_path, params: { manage: 1 }
      post refresh_nightscout_connection_path, params: { manage: 1 }
    end
    assert_equal "running", Nightscout::Backfill.progress[:state]
  ensure
    Nightscout::Backfill.clear_progress
  end

  test "an unknown range and a missing site are both refused with a sentence" do
    post history_nightscout_connection_path, params: { range: "3m", manage: 1 }
    assert_redirected_to profile_path(manage: 1)
    assert_match(/no Nightscout site/, flash[:source_note])

    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    assert_no_enqueued_jobs only: BackfillJob do
      post history_nightscout_connection_path, params: { range: "forever", manage: 1 }
    end
    assert_match(/Pick how far back/, flash[:source_note])
  end

  test "refresh with nothing connected says so" do
    post refresh_nightscout_connection_path

    assert_redirected_to profile_path
    assert_match(/no Nightscout site/, flash[:alert])
  end

  test "profile says how much history is actually stored" do
    get profile_path
    assert_select "span", text: /No readings stored yet\./, count: 0
    assert_select ".section-rule span", text: "Where my data comes from"

    day = Current.today - 1
    GlucoseReading.import([ { measured_at: day.in_time_zone("UTC").noon, value_mgdl: 120,
                              source_uid: "h1", day: day } ])
    DayStat.recompute(day, user: @user)

    get profile_path

    assert_select "span", text: /Holding 1 readings across 1 day/
  end

  test "a connected site with nothing stored says so plainly" do
    stub_nightscout(entries: [])
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    get profile_path

    assert_select "span", text: "No readings stored yet."
  end

  # The source line answers whether data is getting in, which is the question a
  # broken connection actually raises. The address and the probe's own errors
  # stay inside Manage, where they are edited (SPEC §8.8.4).
  test "the source line reports whether anything is arriving" do
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }

    get profile_path
    assert_select ".source__icon[aria-label=?]", "Nothing arriving"
    assert_select ".source__name", text: "Following Nightscout"
  end

  private

  def waiting_walk(target:, days:)
    stub_nightscout
    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "mia-cgm.example.com", api_secret: "secret" } }
    clear_enqueued_jobs
    @user.nightscout_connection.update!(status: "unreachable", consecutive_failures: 3)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "waiting", days: days, target: target, updated_at: Time.current,
                        resume_at: 5.minutes.from_now })
  end

  def stub_nightscout(entries: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ], url: URL)
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{url}/api/v1/status.json}).to_return(body: '{"status":"ok"}', headers: json)
    stub_request(:get, %r{#{url}/api/v1/profile.json})
      .to_return(body: [ { "store" => { "D" => { "timezone" => "Europe/Oslo" } } } ].to_json, headers: json)
    stub_request(:get, %r{#{url}/api/v1/entries}).to_return(body: entries.to_json, headers: json)
    stub_request(:get, %r{#{url}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
  end

  # What the app actually put on the wire to one host, as WebMock saw it.
  def requests_to(host)
    WebMock::RequestRegistry.instance.requested_signatures.hash.keys.select { it.uri.host == host }
  end
  # config/recurring.yml polls every 5 minutes; the screen should say so rather
  # than leaving you to guess.
  test "the profile says how often the sync runs on its own" do
    get profile_path

    assert_select ".meta", text: /checks Nightscout every 5 minutes/
  end
  test "what is stored reads under the sentence about the sync" do
    day = Current.today - 1
    GlucoseReading.import([ { measured_at: day.in_time_zone("UTC").noon, value_mgdl: 120,
                              source_uid: "order-1", day: day } ])
    DayStat.recompute(day, user: @user)

    get profile_path

    body = response.body
    assert_operator body.index("every 5 minutes"), :<, body.index("Holding"),
                    "the holdings line belongs under the one about the schedule"
  end
end
