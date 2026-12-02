require "test_helper"

# The door a follower reads through (SPEC §5.11). Everything here is a GET with
# nothing but a URL behind it.
class Beacon::ReadDoorTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @share, @token = Share.mint!(name: "Mum", kind: "person")
    travel_to NOW
    seed
  end

  teardown { travel_back }

  # ---- what it serves --------------------------------------------------

  test "a valid token serves entries.json newest first with the Nightscout shape" do
    fetch "/api/v1/entries.json"

    assert_response :success
    assert_equal [ 131, 126 ], body.map { it["sgv"] }
    document = body.first
    assert_equal "sgv", document["type"]
    assert_equal "sgv-#{(NOW - 1.hour).to_i}", document["_id"]
    assert_equal "2026-08-21T11:00:00.000Z", document["dateString"]
    assert_equal 0, document["utcOffset"]
  end

  test "count and find[date][$gte] bound the result" do
    fetch "/api/v1/entries.json?count=1"
    assert_equal 1, body.length

    fetch "/api/v1/entries.json?find[date][$gte]=#{((NOW - 90.minutes).to_f * 1000).round}"
    assert_equal [ 131 ], body.map { it["sgv"] }
  end

  test "nothing older than seven days is served" do
    old = NOW - 30.days
    GlucoseReading.import([ { measured_at: old, value_mgdl: 99, day: old.to_date,
                              source_uid: "ancient" } ])

    fetch "/api/v1/entries.json?count=1000&find[date][$gte]=0"

    assert_not_includes body.map { it["sgv"] }, 99
  end

  test "entries/current is the newest one" do
    fetch "/api/v1/entries/current.json"

    assert_equal 1, body.length
    assert_equal 131, body.first["sgv"]
  end

  test "treatments are the raw documents plus _id, created_at, carbs and insulin" do
    fetch "/api/v1/treatments.json"

    document = body.find { it["eventType"] == "Carb Correction" }
    assert_equal "Trio", document["enteredBy"], "the client's own document comes back"
    assert_equal 42.0, document["carbs"]
    assert document.key?("insulin"), "served as null so a client can read it"
    assert_equal "2026-08-21T11:00:00.000Z", document["created_at"]
  end

  test "devicestatus is the ring buffer verbatim" do
    fetch "/api/v1/devicestatus.json"

    assert_equal 1, body.length
    assert_equal "Trio", body.first["device"]
    assert_in_delta 3.421, body.first.dig("openaps", "iob", "iob"), 0.0001
  end

  test "profile.json is the whole document array and profile/current the newest object" do
    fetch "/api/v1/profile.json"
    assert_kind_of Array, body
    assert_equal 9, body.first.dig("store", "default", "carbratio", 0, "value")

    fetch "/api/v1/profile/current.json"
    assert_kind_of Hash, body
    assert_equal "mg/dl", body["units"]
  end

  test "status.json follows the owner's units and range" do
    @user.update!(units: "mgdl", low_mgdl: 80.0, high_mgdl: 160.0)

    fetch "/api/v1/status.json"

    assert_equal "mg/dl", body.dig("settings", "units")
    assert_equal 80, body.dig("settings", "thresholds", "bgTargetBottom")
    assert_not body.dig("settings", "alarmHigh"), "alarms belong to the follower's app"
  end

  test "verifyauth says read but not write" do
    fetch "/api/v1/verifyauth"

    assert body.dig("message", "canRead")
    assert_not body.dig("message", "canWrite")
    assert_not body.dig("message", "isAdmin")
  end

  # LoopFollow and LoopCaregiver are built on the same NightscoutKit as Loop,
  # which reads profiles from the plural path (SPEC §5.10).
  test "the plural profiles path serves the same collection" do
    BasalProfile.create!(starts_at: NOW - 1.day, source_uid: "p-1",
                         schedule: [ { "minutes" => 0, "rate" => 0.8 } ],
                         document: { "defaultProfile" => "Default" })

    fetch "/api/v1/profiles.json"

    assert_response :success
    assert_equal "Default", body.first["defaultProfile"]
  end

  # ---- what it refuses -------------------------------------------------

  test "an api-secret header and ?token= are ignored, not rejected" do
    get "/b/#{@token}/api/v1/entries.json?token=nonsense",
        headers: { "HTTP_API_SECRET" => "nonsense", "HTTP_AUTHORIZATION" => "Bearer nope" }

    assert_response :success
  end

  test "an unknown token is 404 and counts as a failure" do
    get "/b/wrongwrongwrong1/api/v1/entries.json"

    assert_response :not_found
    assert_equal({ "status" => 404, "message" => "Not Found" }, body)

    9.times { get "/b/wrongwrongwrong1/api/v1/entries.json" }

    fetch "/api/v1/entries.json"
    assert_response :too_many_requests
  end

  test "POST under b is 405 and pebble is 404" do
    post "/b/#{@token}/api/v1/entries.json", params: "[]",
         headers: { "CONTENT_TYPE" => "application/json" }
    assert_response :method_not_allowed

    get "/b/#{@token}/api/v1/pebble"
    assert_response :not_found
  end

  # A real follower app asks for both of these before it settles down, and an
  # HTML error page is not an answer (seen 2026-08-30).
  test "the versions we do not implement, and socket.io, are JSON 404s" do
    # `/api/v3/entries` is served now (SPEC §5.15); these are not.
    [ "/b/#{@token}/api/v3/food",
      "/b/#{@token}/api/v4/entries",
      "/b/#{@token}/socket.io/?transport=polling" ].each do |path|
      get path

      assert_response :not_found, path
      assert_equal({ "status" => 404, "message" => "Not Found" }, JSON.parse(response.body), path)
    end
  end

  test "the same at the root, where Nightscout serves socket.io" do
    get "/socket.io/?transport=polling&EIO=4"
    assert_response :not_found
    assert_equal({ "status" => 404, "message" => "Not Found" }, JSON.parse(response.body))

    # No password needed to be told an address does not exist. `/api/v3/entries`
    # is not one of those any more - it is the uploader's door (SPEC §5.16) -
    # but `/api/v3/version` still is, which is what nightguard's fallback reads.
    get "/api/v3/version"
    assert_response :not_found
    assert_equal({ "status" => 404, "message" => "Not Found" }, JSON.parse(response.body))

    get "/api/v3/entries"
    assert_response :unauthorized
  end

  # The count lives in the cache store, a plain table in production, and the
  # token is the permission to read: only its digest may be the key (SPEC §6.6).
  test "the rate limit counts under the token's digest, never the token" do
    fetch "/api/v1/entries.json"

    counted = ->(by) { Rails.cache.read("rate-limit:beacon/read_door:#{by}") }

    assert_nil counted.call(@token), "the token itself must not be a cache key"
    assert_equal 1, counted.call(Beacon::Secret.digest(@token))
  end

  # ---- the handshake a real follower makes first (SPEC §5.13) -----------

  test "the v2 handshake answers Nightscout's five keys for a valid share" do
    fetch "/api/v2/authorization/request/#{@token}"

    assert_response :success
    assert_equal %w[exp iat permissionGroups sub token], body.keys.sort
    assert_equal @token, body["token"]
    assert_equal "Mum", body["sub"]
    assert_equal [ [ "*:*:read" ] ], body["permissionGroups"]
    assert_equal NOW.to_i, body["iat"]
    assert_equal((NOW + 8.hours).to_i, body["exp"])
  end

  # The path is the credential. What an app put in its own token field is
  # whatever its settings screen collected, and §5.11 ignores that rather than
  # rejecting it - an app that guessed wrong should still connect.
  test "the token in the last segment is ignored, not rejected" do
    fetch "/api/v2/authorization/request/whatever-the-app-had"

    assert_response :success
    assert_equal @token, body["token"]
  end

  test "the handshake counts as the first fetch" do
    assert_predicate @share, :never_fetched?

    fetch "/api/v2/authorization/request/#{@token}"

    assert_equal NOW, @share.reload.first_fetched_at
  end

  # The address is what goes into a follower app's settings screen, not a page.
  # A person will still tap it, and an HTML error page is not an answer (SPEC
  # §5.11) - nor is it a reason to call the share connected.
  test "the bare address answers JSON and does not count as a fetch" do
    [ "/b/#{@token}", "/b/#{@token}/" ].each do |path|
      get path

      assert_response :not_found, path
      assert_equal({ "status" => 404, "message" => "Not Found" }, JSON.parse(response.body), path)
    end

    assert_predicate @share.reload, :never_fetched?
  end

  test "a refusal under a real address does not count as a fetch either" do
    fetch "/api/v1/pebble"

    assert_response :not_found
    assert_predicate @share.reload, :never_fetched?
  end

  test "the handshake at an address that is not a share is 404, like everything else" do
    get "/b/wrongwrongwrong1/api/v2/authorization/request/wrongwrongwrong1"

    assert_response :not_found
    assert_equal({ "status" => 404, "message" => "Not Found" }, JSON.parse(response.body))
  end

  test "the handshake serves nothing in Sidecar" do
    @user.update!(source_mode: "sidecar")

    fetch "/api/v2/authorization/request/#{@token}"

    assert_response :not_found
  end

  test "the handshake is a GET only" do
    post "/b/#{@token}/api/v2/authorization/request/#{@token}"

    assert_response :not_found
  end

  test "neither token in the handshake path reaches the log" do
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)

    fetch "/api/v2/authorization/request/#{@token}"

    assert_no_match(/#{Regexp.escape(@token)}/, captured.string)
    assert_match(/auth_token=\[FILTERED\]/, captured.string)
    assert_match(%r{/b/_/api/v2/authorization/request/_}, captured.string)
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  test "Sidecar serves nothing" do
    @user.update!(source_mode: "sidecar")

    fetch "/api/v1/entries.json"

    assert_response :not_found
  end

  test "a dormant share serves nothing" do
    @share.fetched!
    travel 31.days

    fetch "/api/v1/entries.json"

    assert_response :not_found
  end

  test "an unfetched device share past seven days serves nothing" do
    device, token = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
    travel 8.days

    get "/b/#{token}/api/v1/entries.json"

    assert_response :not_found
    assert_predicate device.reload, :never_fetched?
  end

  # ---- what it says about itself ---------------------------------------

  test "every response is no-store, no-referrer, noindex" do
    fetch "/api/v1/entries.json"

    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_equal "noindex", response.headers["X-Robots-Tag"]
  end

  test "the first fetch stamps first_fetched_at" do
    assert_predicate @share, :never_fetched?

    fetch "/api/v1/entries.json"

    assert_equal NOW, @share.reload.first_fetched_at
    assert_equal :live, @share.state

    travel 5.minutes
    fetch "/api/v1/entries.json"
    assert_equal NOW, @share.reload.first_fetched_at, "the since date never moves"
  end

  test "the token never appears in the log" do
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)

    fetch "/api/v1/entries.json"

    assert_no_match(/#{Regexp.escape(@token)}/, captured.string)
    assert_match(/share_token=\[FILTERED\]/, captured.string)
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  test "notes and tags never leave" do
    Tag.seed_library!
    DayTag.create!(tag: Tag.first, day: NOW.to_date)
    Question.create!(text: "Ask about the dawn rise")

    %w[entries treatments devicestatus profile].each do |collection|
      fetch "/api/v1/#{collection}.json"

      assert_no_match(/#{Tag.first.name}/, response.body)
      assert_no_match(/dawn rise/, response.body)
    end
  end

  test "there is no route that could serve the diary" do
    %w[day_tags questions appointments reports diary profile_page].each do |thing|
      get "/b/#{@token}/#{thing}"
      assert_response :not_found
    end
  end

  private

  def body = @body ||= response.body.presence && JSON.parse(response.body)

  def fetch(path)
    @body = nil
    get "/b/#{@token}#{path}"
  end

  def seed
    GlucoseReading.import([
      { measured_at: NOW - 1.hour, value_mgdl: 131, day: NOW.to_date, source_uid: "sgv-#{(NOW - 1.hour).to_i}" },
      { measured_at: NOW - 2.hours, value_mgdl: 126, day: NOW.to_date, source_uid: "sgv-#{(NOW - 2.hours).to_i}" }
    ])
    Treatment.import([
      { occurred_at: NOW - 1.hour, day: NOW.to_date, kind: "carbs", carbs: 42.0,
        label: "Carb Correction", source_uid: "UUID-1",
        raw: { "eventType" => "Carb Correction", "carbs" => 42, "enteredBy" => "Trio" } },
      { occurred_at: NOW - 90.minutes, day: NOW.to_date, kind: "note", label: "Note",
        source_uid: "UUID-2", raw: { "eventType" => "Note", "notes" => "sensor change" } }
    ])
    Beacon::RingBuffer.store(JSON.parse(Rails.root.join("test/fixtures/files/beacon/trio/devicestatus.json").read)
                                 .merge("_id" => "ds-1"),
                             recorded_at: NOW - 3.minutes, device: "Trio")
    document = JSON.parse(Rails.root.join("test/fixtures/files/beacon/trio/profile.json").read)
    BasalProfile.create!(starts_at: NOW - 1.day, source_uid: "p1",
                         schedule: [ { "minutes" => 0, "rate" => 0.6 } ], document: document)
  end
end
