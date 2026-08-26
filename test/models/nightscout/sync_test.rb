require "test_helper"

class Nightscout::SyncTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(
      url: URL, api_secret: "secret", status: "ok",
      last_synced_at: Time.utc(2026, 8, 18, 12), auth_kind: "api_secret"
    )
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
    # Every sync asks the loop what it had on board; the tests that care about
    # the answer stub it again with something in it.
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)
  end

  test "it asks for everything since the last sync, overlapping by six hours" do
    asked_from = nil
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do |request|
      asked_from = CGI.parse(request.uri.query)["find[date][$gte]"].first.to_i
      { body: "[]", headers: json }
    end
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    previously_synced_at = @connection.last_synced_at
    Nightscout::Sync.new(@connection, capabilities: standard).run

    expected = ((previously_synced_at - Nightscout::Sync::OVERLAP).to_f * 1000).round
    assert_in_delta expected, asked_from, 1000
  end

  test "it imports readings and rebuilds the days they touch" do
    at = Time.utc(2026, 8, 18, 18)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return(body: [ entry(at, 100, "a"), entry(at + 5.minutes, 300, "b") ].to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json})
      .to_return(body: [ bolus(at, 5.5, "t1") ].to_json, headers: json)

    assert Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 2, GlucoseReading.count
    assert_equal 1, Treatment.count
    stat = DayStat.find_by!(day: Date.new(2026, 8, 18))
    assert_equal 2, stat.readings_count
    assert_in_delta 5.5, stat.bolus_units, 0.0001
    assert_equal "ok", @connection.reload.status
  end

  test "running it twice adds nothing and changes no counts" do
    at = Time.utc(2026, 8, 18, 18)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return(body: [ entry(at, 100, "a") ].to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json})
      .to_return(body: [ bolus(at, 5.5, "t1") ].to_json, headers: json)

    Nightscout::Sync.new(@connection, capabilities: standard).run
    counts = [ GlucoseReading.count, Treatment.count, DayStat.count ]
    Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal counts, [ GlucoseReading.count, Treatment.count, DayStat.count ]
  end

  test "a changed reading value is updated in place, not duplicated" do
    at = Time.utc(2026, 8, 18, 18)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return({ body: [ entry(at, 100, "a") ].to_json, headers: json },
                 { body: [ entry(at, 155, "a") ].to_json, headers: json })
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Sync.new(@connection, capabilities: standard).run
    Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 1, GlucoseReading.count
    assert_equal 155, GlucoseReading.first.value_mgdl
  end

  test "the basal profile is refreshed" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    remove_request_stub(@profile_stub) if @profile_stub
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(
      body: [ { "_id" => "p1", "startDate" => "2026-01-01T00:00:00Z", "defaultProfile" => "D",
                "store" => { "D" => { "basal" => [ { "time" => "00:00", "value" => 0.8 } ] } } } ].to_json,
      headers: json
    )

    Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 1, BasalProfile.count
    assert_equal [ { "minutes" => 0, "rate" => 0.8 } ], BasalProfile.first.schedule
  end

  test "a failed sync never raises and never clears what is already stored" do
    GlucoseReading.import([ { measured_at: Time.utc(2026, 8, 18, 12), value_mgdl: 120,
                              source_uid: "old", day: Date.new(2026, 8, 18) } ])
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_timeout

    assert_not Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 1, GlucoseReading.count
    assert_equal "unreachable", @connection.reload.status
    assert @connection.last_error.present?
  end

  test "a first sync with no previous run still reaches back a couple of days" do
    @connection.update!(last_synced_at: nil)
    request = stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_requested request
  end

  test "the capability probe runs once and its conclusions stick to the connection" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Sync.new(@connection).run
    assert @connection.reload.capabilities.present?

    WebMock.reset_executed_requests!
    Nightscout::Sync.new(@connection).run

    # Probe requests are the tiny-count ones (2 and 5); a remembered probe
    # asks none of them.
    assert_not_requested(:get, %r{#{URL}/api/v1/entries}) do |request|
      request.uri.query.to_s.match?(/count=[25](&|\z)/)
    end
  end

  # ---- what the loop had on board (SPEC §5.8) ----

  test "it imports what the loop said was on board for the window" do
    at = Time.utc(2026, 8, 18, 18)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json})
      .to_return(body: [ status_doc(at, -0.4, "d1"), status_doc(at + 5.minutes, 1.2, "d2") ].to_json,
                 headers: json)

    assert Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 2, OnBoardSample.count
    assert_in_delta(-0.4, OnBoardSample.chronological.first.iob, 0.0001)
  end

  test "syncing twice leaves the sample count where it was" do
    at = Time.utc(2026, 8, 18, 18)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json})
      .to_return(body: [ status_doc(at, -0.4, "d1"), status_doc(at, 1.2, "d2") ].to_json,
                 headers: json)

    Nightscout::Sync.new(@connection, capabilities: standard).run
    before = OnBoardSample.count
    Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 2, before
    assert_equal before, OnBoardSample.count
  end

  test "the devicestatus window is asked for in the Z form" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    asked_from = nil
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do |request|
      asked_from ||= CGI.parse(request.uri.query)["find[created_at][$gte]"].first
      { body: "[]", headers: json }
    end

    previously_synced_at = @connection.last_synced_at
    Nightscout::Sync.new(@connection, capabilities: standard).run

    # Nocturne ignores a +00:00 offset and answers with the newest 1000
    # documents instead, and a 200 to go with it (NIGHTSCOUT-DATA.md §2).
    assert_match(/Z\z/, asked_from)
    expected = previously_synced_at - Nightscout::Sync::OVERLAP
    assert_in_delta expected.to_f, Time.parse(asked_from).to_f, 60
  end

  # An instance with the collection turned off answers 404, and an MDI user's
  # has nothing to give. Neither may fail a sync that imported readings fine.
  test "a devicestatus the instance does not serve leaves the sync a success" do
    at = Time.utc(2026, 8, 18, 18)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return(body: [ entry(at, 100, "a") ].to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(status: 404)

    assert Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal 1, GlucoseReading.count
    assert_equal 0, OnBoardSample.count
    assert_equal "ok", @connection.reload.status
    assert_nil @connection.last_error
  end

  test "a devicestatus timeout is not the sync's problem either" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_timeout

    assert Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_equal "ok", @connection.reload.status
  end

  # The bulk path exists for servers that ignore date filters (SPEC §5.4). A
  # cgm-remote-monitor asked for a page with no window answers with the last
  # four days and calls it success (NIGHTSCOUT-DATA.md §9), so the branch must
  # never be entered against an instance that filters.
  test "a filtering instance is never asked for a page without a window" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Sync.new(@connection, capabilities: standard).run

    assert_not_requested(:get, %r{#{URL}/api/v1/entries}) { |request| lower_bound(request).nil? }
    assert_not_requested(:get, %r{#{URL}/api/v1/treatments.json}) { |request| lower_bound(request).nil? }
  end

  test "an unexpected crash marks the connection and re-raises for the job retry" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_raise(RuntimeError.new("boom"))

    assert_raises(RuntimeError) { Nightscout::Sync.new(@connection, capabilities: standard).run }

    @connection.reload
    assert_equal "unreachable", @connection.status
    assert_match(/will be retried/, @connection.last_error)
    assert_match(/RuntimeError/, @connection.last_error)
  end

  private

  # A well-behaved instance: the general entries endpoint, working filters.
  def standard = Nightscout::Capabilities.assuming

  # The lower bound of the window a request asked for, whichever field the
  # collection filters on; nil means it asked for no window at all.
  def lower_bound(request)
    query = CGI.parse(request.uri.query.to_s)
    query["find[date][$gte]"].first || query["find[created_at][$gte]"].first
  end

  def json = { "Content-Type" => "application/json" }

  def entry(at, sgv, id)
    { "_id" => id, "date" => (at.to_f * 1000).round, "sgv" => sgv }
  end

  def bolus(at, units, id)
    { "_id" => id, "created_at" => at.iso8601, "eventType" => "Meal Bolus", "insulin" => units }
  end

  def status_doc(at, iob, id)
    { "_id" => id, "device" => "Trio", "created_at" => at.iso8601,
      "openaps" => { "iob" => { "iob" => iob, "basaliob" => -0.2, "bolusiob" => 0.3 },
                     "suggested" => { "COB" => 0 } } }
  end
end
