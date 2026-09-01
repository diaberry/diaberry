require "test_helper"

# A follower that discards the site path (SPEC §5.14).
#
# xDrip4iOS builds every request from host and scheme with the path as a
# constant, so `/b/<token>` never reaches the server and the share token
# arrives as `?token=` or in `API-SECRET` instead. Everything such an app asks
# for is already served; this is only about knowing which share is asking.
class Beacon::RootShareTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @credential, @password = UploadCredential.mint!(claimed: true)
    @share, @token = Share.mint!(name: "Mum", kind: "person")
    travel_to NOW
    seed
  end

  teardown { travel_back }

  # ---- what a share may read at the root --------------------------------

  test "the exact requests xDrip4iOS makes are all answered" do
    # Straight from Endpoint+Nightscout.swift and NightscoutSyncManager.swift.
    get "/api/v1/entries/sgv.json?count=1&token=#{@token}"
    assert_response :success
    assert_equal [ 131 ], body.map { it["sgv"] }

    fetch "/api/v1/status.json"
    assert_response :success
    assert_equal "Diaberry", body["name"]

    fetch "/api/v1/treatments?find[created_at][$gte]=#{(NOW - 1.day).iso8601}"
    assert_response :success
    assert_equal 2, body.length

    fetch "/api/v1/devicestatus"
    assert_response :success

    fetch "/api/v1/profile"
    assert_response :success

    fetch "/api/v1/experiments/test"
    assert_response :success
  end

  # nightguard sends the access token raw in API-SECRET rather than in the
  # query, on the calls it routes that way.
  test "the token is taken from an API-SECRET header as well" do
    get "/api/v1/entries/sgv.json?count=1", headers: { "HTTP_API_SECRET" => @token }

    assert_response :success
    assert_equal [ 131 ], body.map { it["sgv"] }
  end

  test "a share is told it cannot write" do
    fetch "/api/v1/verifyauth"

    assert_response :success
    assert_equal true, body.dig("message", "canRead")
    assert_equal false, body.dig("message", "canWrite")
  end

  test "the first read at the root stamps the share, like the read door" do
    assert_predicate @share, :never_fetched?

    fetch "/api/v1/entries/sgv.json"

    assert_equal NOW, @share.reload.first_fetched_at
  end

  # ---- what it may not do ----------------------------------------------

  test "a share token cannot write anything" do
    [ [ :post, "/api/v1/entries" ], [ :post, "/api/v1/treatments" ],
      [ :put, "/api/v1/treatments" ], [ :post, "/api/v1/devicestatus" ],
      [ :post, "/api/v1/profile" ], [ :delete, "/api/v1/entries" ] ].each do |verb, path|
      send(verb, "#{path}?token=#{@token}", params: "[]",
           headers: { "CONTENT_TYPE" => "application/json" })

      assert_response :unauthorized, "#{verb.upcase} #{path}"
    end

    delete "/api/v1/treatments/UUID-1?token=#{@token}"
    assert_response :unauthorized

    assert_equal 2, Treatment.count, "nothing a share sent may reach the tables"
  end

  test "an unknown token is 401 and costs the address" do
    get "/api/v1/entries/sgv.json?token=wrongwrongwrong1"

    assert_response :unauthorized
    assert_equal({ "status" => 401, "message" => "Unauthorized", "description" => "Invalid/Missing" },
                 body)

    9.times { get "/api/v1/entries/sgv.json?token=wrongwrongwrong1" }

    get "/api/v1/status.json", headers: { "HTTP_API_SECRET" => Digest::SHA1.hexdigest(@password) }
    assert_response :too_many_requests
  end

  # The uploader's budget went up to 1200 a minute for AndroidAPS's first
  # connect (SPEC §5.16); a follower's did not, and the split keys on what the
  # request **authenticated as**. This is the half that has to stay put.
  test "a share is still held to a follower's hundred and twenty a minute" do
    120.times do |i|
      fetch "/api/v1/entries/sgv.json"
      assert_response :success, "read #{i + 1} was refused with #{response.status}"
    end

    fetch "/api/v1/entries/sgv.json"
    assert_response :too_many_requests
  end

  test "a share reads nothing in Sidecar" do
    @user.update!(source_mode: "sidecar")

    fetch "/api/v1/entries/sgv.json"

    assert_response :unauthorized
  end

  test "a dormant share reads nothing" do
    @share.fetched!
    travel 31.days

    fetch "/api/v1/entries/sgv.json"

    assert_response :unauthorized
  end

  test "nothing of the diary's own is reachable at the root" do
    fetch "/api/v1/entries/sgv.json"

    assert_no_match(/dawn rise/, response.body)
  end

  # ---- what must not have changed --------------------------------------

  test "the upload password still opens the door for writing" do
    post "/api/v1/entries.json", params: [ { "date" => (NOW.to_f * 1000).round, "sgv" => 100 } ].to_json,
         headers: { "HTTP_API_SECRET" => Digest::SHA1.hexdigest(@password),
                    "CONTENT_TYPE" => "application/json" }

    assert_response :success
    assert_equal 3, GlucoseReading.count
  end

  test "a request with neither credential is still 401" do
    get "/api/v1/entries/sgv.json"

    assert_response :unauthorized
  end

  test "the token never appears in the log" do
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)

    fetch "/api/v1/entries/sgv.json"

    assert_no_match(/#{Regexp.escape(@token)}/, captured.string)
    assert_match(/token=\[FILTERED\]/, captured.string)
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  private

  def body = @body ||= response.body.presence && JSON.parse(response.body)

  def fetch(path)
    @body = nil
    separator = path.include?("?") ? "&" : "?"
    get "#{path}#{separator}token=#{@token}"
  end

  def seed
    GlucoseReading.import([
      { measured_at: NOW - 1.hour, value_mgdl: 131, day: NOW.to_date, source_uid: "sgv-1" },
      { measured_at: NOW - 2.hours, value_mgdl: 126, day: NOW.to_date, source_uid: "sgv-2" }
    ])
    Treatment.import([
      { occurred_at: NOW - 1.hour, day: NOW.to_date, kind: "carbs", carbs: 42.0,
        label: "Carb Correction", source_uid: "UUID-1",
        raw: { "eventType" => "Carb Correction", "carbs" => 42 } },
      { occurred_at: NOW - 90.minutes, day: NOW.to_date, kind: "note", label: "Note",
        source_uid: "UUID-2", raw: { "eventType" => "Note", "notes" => "sensor change" } }
    ])
    Question.create!(text: "Ask about the dawn rise")
  end
end
