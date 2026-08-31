require "test_helper"

# One test per real client, each making the request that client actually makes,
# taken from its own source (`BEACON-DATA.md`). Not a substitute for pointing a
# phone at it — a guard that the last client wired up did not break the one
# before, which is the failure this file exists to catch.
#
# Nothing here branches on `users.aid_app`: that column is display copy, and
# both doors classify from the document in front of them. There is no setting
# to get wrong.
class Beacon::ClientCompatibilityTest < ActionDispatch::IntegrationTest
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

  # ---- the two uploaders ------------------------------------------------

  test "Trio uploads and deletes exactly as it did" do
    aid :post, "/api/v1/entries.json",
        [ { "date" => ms(NOW), "sgv" => 142, "type" => "sgv", "direction" => "Flat" } ]
    assert_response :success
    assert_equal 1, body.length

    aid :post, "/api/v1/treatments.json",
        [ { "eventType" => "Carb Correction", "carbs" => 30, "enteredBy" => "Trio",
            "id" => "TRIO-UUID-1", "created_at" => NOW.iso8601 } ]
    assert_response :success

    # Both delete shapes Trio was seen to send.
    aid_get :delete, "/api/v1/treatments.json?find[id][$eq]=TRIO-UUID-1"
    assert_response :success
    assert_equal 0, Treatment.where(source_uid: "TRIO-UUID-1").count

    aid :post, "/api/v1/treatments.json",
        [ { "eventType" => "Exercise", "duration" => 30, "enteredBy" => "Trio",
            "created_at" => NOW.iso8601 } ]
    aid_get :delete, "/api/v1/treatments.json?find[created_at][$eq]=#{NOW.iso8601}"
    assert_response :success
  end

  test "Loop uploads, edits and deletes exactly as NightscoutKit does" do
    aid_get :get, "/api/v1/experiments/test"
    assert_response :success

    aid :post, "/api/v1/treatments",
        [ { "eventType" => "Meal Bolus", "insulin" => 4.2, "carbs" => 55,
            "enteredBy" => "loop://iPhone", "syncIdentifier" => "LOOP-SYNC-1",
            "created_at" => NOW.iso8601 } ]
    assert_response :success
    assert_equal 1, body.length
    assert_equal "LOOP-SYNC-1", body.first["_id"], "Loop reads _id out of every echoed object"

    # A carb edit: same syncIdentifier, moved time, sent as a PUT.
    aid :put, "/api/v1/treatments",
        { "eventType" => "Meal Bolus", "insulin" => 4.2, "carbs" => 70,
          "enteredBy" => "loop://iPhone", "syncIdentifier" => "LOOP-SYNC-1",
          "created_at" => (NOW + 5.minutes).iso8601 }
    assert_response :success
    assert_equal 1, Treatment.where(source_uid: "LOOP-SYNC-1").count
    assert_in_delta 70.0, Treatment.find_by(source_uid: "LOOP-SYNC-1").carbs, 0.001

    aid_get :delete, "/api/v1/treatments/LOOP-SYNC-1"
    assert_response :success
    assert_equal 0, Treatment.where(source_uid: "LOOP-SYNC-1").count
  end

  test "Loop's devicestatus keeps the basal IOB half it sends" do
    aid :post, "/api/v1/devicestatus",
        [ { "device" => "loop://iPhone", "created_at" => NOW.iso8601,
            "loop" => { "iob" => { "iob" => -0.35, "basaliob" => -0.8 },
                        "cob" => { "cob" => 12.0 } } } ]

    assert_response :success
    sample = OnBoardSample.sole
    assert_in_delta(-0.8, sample.basal_iob, 0.001)
    assert_nil sample.bolus_iob, "Loop sends none and nothing works one out"
  end

  # The regression that prompted this file: `offered_share_token` reads the
  # same `api-secret` header an AID sends its password in, so keying the
  # follower rate limit off "a token was offered" put every upload under a
  # follower's 120 a minute and refused the 121st.
  test "an AID uploading fast keeps the write door's own limit" do
    150.times do |i|
      aid :post, "/api/v1/entries.json", [ { "date" => ms(NOW) + i, "sgv" => 100 } ]

      assert_response :success, "upload #{i + 1} was refused with #{response.status}"
    end
  end

  # ---- the three followers ----------------------------------------------

  test "GlucoseBar: the v2 handshake, then v3 entries under the path" do
    get "/b/#{@token}/api/v2/authorization/request/#{@token}"
    assert_response :success
    assert_equal [ [ "*:*:read" ] ], body["permissionGroups"]

    reset_body
    get "/b/#{@token}/api/v3/entries?sort$desc=date" \
        "&fields=sgv,trend,direction,date,identifier&limit=288"
    assert_response :success
    assert_equal [ 131, 126 ], body["result"].map { it["sgv"] }
  end

  test "Zukka: v1 at the origin root, with the token in the query" do
    # xDrip4iOS builds from host and scheme only, so nothing carries the path.
    { "/api/v1/status.json" => nil,
      "/api/v1/entries/sgv.json?count=1" => 1,
      "/api/v1/devicestatus" => nil,
      "/api/v1/profile" => nil,
      "/api/v1/experiments/test" => nil }.each_key do |path|
      reset_body
      separator = path.include?("?") ? "&" : "?"
      get "#{path}#{separator}token=#{@token}"

      assert_response :success, path
    end
  end

  test "nightguard: v3 under the path, v1 as the fallback, and 404 at the root" do
    get "/b/#{@token}/api/v3/version"
    assert_response :success

    # Its legacy path keeps the prefix and sends the token raw in API-SECRET.
    reset_body
    get "/b/#{@token}/api/v1/entries.json?count=20"
    assert_response :success
    assert_equal 2, body.length

    # 404 at the root is what tells it to use v1; a 401 there is a hard failure
    # it does not recover from.
    reset_body
    get "/api/v3/version?token=#{@token}"
    assert_response :not_found
  end

  test "a follower cannot write through either door" do
    post "/api/v1/entries.json?token=#{@token}", params: "[]",
         headers: { "CONTENT_TYPE" => "application/json" }
    assert_response :unauthorized

    post "/b/#{@token}/api/v1/entries.json", params: "[]",
         headers: { "CONTENT_TYPE" => "application/json" }
    assert_response :method_not_allowed
  end

  private

  def body = @body ||= response.body.presence && JSON.parse(response.body)
  def reset_body = @body = nil
  def ms(time) = (time.to_f * 1000).round

  def secret_header
    { "HTTP_API_SECRET" => Digest::SHA1.hexdigest(@password),
      "CONTENT_TYPE" => "application/json" }
  end

  def aid(verb, path, payload)
    reset_body
    send(verb, path, params: payload.to_json, headers: secret_header)
  end

  def aid_get(verb, path)
    reset_body
    send(verb, path, headers: secret_header)
  end

  def seed
    GlucoseReading.import([
      { measured_at: NOW - 1.hour, value_mgdl: 131, day: NOW.to_date, source_uid: "sgv-1" },
      { measured_at: NOW - 2.hours, value_mgdl: 126, day: NOW.to_date, source_uid: "sgv-2" }
    ])
  end
end
