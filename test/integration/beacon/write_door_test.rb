require "test_helper"

# The door an AID uploads through (SPEC §5.10). Every request here is shaped
# the way Trio or Loop actually shapes it.
class Beacon::WriteDoorTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 8, 21, 12, 30)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @credential, @password = UploadCredential.mint!(claimed: true)
    travel_to NOW
  end

  teardown { travel_back }

  # ---- the way in ------------------------------------------------------

  test "Trio's connect test note is stored and answered with an array" do
    as_trio :post, "/api/v1/treatments.json",
            { "eventType" => "Note", "enteredBy" => "Trio", "notes" => "Trio connected" }

    assert_response :success
    assert_kind_of Array, body
    assert_equal 1, body.length
    assert body.first["_id"].present?
    assert_equal "Trio connected", Treatment.sole.raw["notes"]
  end

  test "a request without the header is 401 with Nightscout's body" do
    post "/api/v1/treatments.json", params: "[]", headers: { "CONTENT_TYPE" => "application/json" }

    assert_response :unauthorized
    assert_equal({ "status" => 401, "message" => "Unauthorized", "description" => "Invalid/Missing" },
                 body)
  end

  test "the SHA512 form is accepted" do
    post "/api/v1/entries.json", params: "[]",
         headers: header(Digest::SHA512.hexdigest(@password))

    assert_response :success
  end

  test "the plaintext password is refused" do
    post "/api/v1/entries.json", params: "[]", headers: header(@password)

    assert_response :unauthorized
  end

  test "?secret= is accepted" do
    post "/api/v1/entries.json?secret=#{Digest::SHA1.hexdigest(@password)}",
         params: "[]", headers: { "CONTENT_TYPE" => "application/json" }

    assert_response :success
  end

  test "Sidecar mode answers 401" do
    @user.update!(source_mode: "sidecar")

    as_trio :post, "/api/v1/entries.json", []

    assert_response :unauthorized
    assert_equal 0, GlucoseReading.count
  end

  test "a pending credential authenticates before the account exists" do
    User.delete_all
    UploadCredential.delete_all
    _pending, password = UploadCredential.mint!(claimed: false)

    post "/api/v1/entries.json", params: fixture("trio/entries").to_json,
         headers: header(Digest::SHA1.hexdigest(password))

    assert_response :success
    assert_equal 2, GlucoseReading.count
  end

  # The wizard's leftover meeting a Default account: Trio was connected on the
  # connect step, and the row was never claimed. It used to be refused for
  # ever; it is the key the phone was given, so the door claims it.
  test "a pending credential once a Default account exists is claimed on its first request" do
    UploadCredential.delete_all
    _pending, password = UploadCredential.mint!(claimed: false)

    post "/api/v1/entries.json", params: fixture("trio/entries").to_json,
         headers: header(Digest::SHA1.hexdigest(password))

    assert_response :success
    assert_equal 2, GlucoseReading.count
    assert_not_predicate UploadCredential.sole, :pending?
  end

  test "the handshake claims a pending credential the same way" do
    UploadCredential.delete_all
    _pending, password = UploadCredential.mint!(claimed: false)

    get "/api/v2/authorization/request/#{password}"

    assert_response :success
    assert_not_predicate UploadCredential.sole, :pending?
  end

  test "a pending credential in Sidecar is still refused, and stays pending" do
    @user.update!(source_mode: "sidecar")
    UploadCredential.delete_all
    _pending, password = UploadCredential.mint!(claimed: false)

    post "/api/v1/entries.json", params: "[]", headers: header(Digest::SHA1.hexdigest(password))

    assert_response :unauthorized
    assert_predicate UploadCredential.sole, :pending?
  end

  # What the setup screen reads to tell "nothing arrived" from "arrived and
  # was turned down" (SPEC §8.1).
  test "a wrong password is recorded on the credential, and a right one is not" do
    post "/api/v1/entries.json", params: "[]", headers: header("deadbeef")
    assert_response :unauthorized
    assert_not_nil @credential.reload.last_refused_at

    @credential.update_columns(last_refused_at: nil)
    as_trio :post, "/api/v1/entries.json", []
    assert_response :success
    assert_nil @credential.reload.last_refused_at
  end

  test "a request offering no password at all records no refusal" do
    post "/api/v1/entries.json", params: "[]", headers: { "CONTENT_TYPE" => "application/json" }

    assert_response :unauthorized
    assert_nil @credential.reload.last_refused_at
  end

  # AndroidAPS sends the password as a Bearer, because the v2 handshake hands
  # the pasted credential straight back rather than minting a JWT (SPEC §5.13).
  # The Bearer is therefore the raw password, and this door takes it.
  test "the raw password as a Bearer is accepted" do
    post "/api/v1/entries.json", params: "[]",
         headers: { "HTTP_AUTHORIZATION" => "Bearer #{@password}",
                    "CONTENT_TYPE" => "application/json" }

    assert_response :success
  end

  test "the hashed password as a Bearer is accepted too" do
    post "/api/v1/entries.json", params: "[]",
         headers: { "HTTP_AUTHORIZATION" => "Bearer #{Digest::SHA1.hexdigest(@password)}",
                    "CONTENT_TYPE" => "application/json" }

    assert_response :success
  end

  test "an empty Bearer is 401 and not an attempt at a password" do
    post "/api/v1/entries.json", params: "[]",
         headers: { "HTTP_AUTHORIZATION" => "Bearer ", "CONTENT_TYPE" => "application/json" }

    assert_response :unauthorized
  end

  test "a Bearer is never read as a share token" do
    _share, token = Share.mint!(name: "Mum", kind: "person")

    get "/api/v1/entries.json", headers: { "HTTP_AUTHORIZATION" => "Bearer #{token}" }

    assert_response :unauthorized
  end

  # AndroidAPS's opening move, every time its token cache is cold: an empty
  # Bearer, the 401 it expects, the handshake, then the same request again.
  # Ten cycles must not lock the address out - the handshake forgets the
  # failure it just caused.
  test "the empty-Bearer, handshake, retry dance never accumulates a lockout" do
    12.times do
      post "/api/v1/entries.json", params: "[]",
           headers: { "HTTP_AUTHORIZATION" => "Bearer ", "CONTENT_TYPE" => "application/json" }
      assert_response :unauthorized

      get "/api/v2/authorization/request/#{@password}"
      assert_response :success
      assert_equal @password, body["token"], "the credential comes back as the Bearer to use"

      @body = nil
      post "/api/v1/entries.json", params: "[]",
           headers: { "HTTP_AUTHORIZATION" => "Bearer #{@password}",
                      "CONTENT_TYPE" => "application/json" }
      assert_response :success
      @body = nil
    end
  end

  test "ten failed secrets in a minute lock the address out for a minute" do
    10.times do
      post "/api/v1/entries.json", params: "[]", headers: header("deadbeef")
      assert_response :unauthorized
    end

    as_trio :post, "/api/v1/entries.json", []

    assert_response :too_many_requests
    assert_equal({ "status" => 429, "message" => "Too Many Requests" }, body)

    travel 61.seconds
    as_trio :post, "/api/v1/entries.json", []
    assert_response :success
  end

  # ---- entries ---------------------------------------------------------

  test "POST entries.json with Trio docs stores readings and echoes them in order" do
    documents = fixture("trio/entries")

    as_trio :post, "/api/v1/entries.json", documents

    assert_response :success
    assert_equal documents.length, body.length
    assert_equal documents.map { it["sgv"] }, body.map { it["sgv"] }
    assert_equal [ "sgv-1787303700", "sgv-1787304000" ], body.map { it["_id"] }
    assert_equal 2, GlucoseReading.count
  end

  test "a single entry without date answers []" do
    as_trio :post, "/api/v1/entries.json", { "sgv" => 126, "type" => "sgv" }

    assert_response :success
    assert_equal [], body
    assert_equal 0, GlucoseReading.count
  end

  test "POST entries with a Loop array of sgv and mbg echoes every element and stores the sgv" do
    as_loop :post, "/api/v1/entries", fixture("loop/entries")

    assert_response :success
    assert_equal 2, body.length
    assert_equal 1, GlucoseReading.count
    assert_equal "loop://Mia's iPhone", GlucoseReading.sole.device
    assert body.all? { it["_id"].is_a?(String) }, "Loop refuses a batch whose ids are not strings"
  end

  test "GET entries/sgv.json with a count and a dateString bound answers the readings" do
    as_trio :post, "/api/v1/entries.json", fixture("trio/entries")

    as_trio :get, "/api/v1/entries/sgv.json?count=1600&find[dateString][$gte]=2026-08-21T09:00:00.000Z"

    assert_response :success
    assert_equal [ 131, 126 ], body.map { it["sgv"] }, "newest first"
    assert_equal "sgv", body.first["type"]
  end

  # ---- treatments ------------------------------------------------------

  test "POST treatments defaults created_at" do
    as_trio :post, "/api/v1/treatments.json", [ { "eventType" => "Note", "notes" => "hello" } ]

    assert_equal "2026-08-21T12:30:00.000Z", body.first["created_at"]
    assert_equal NOW, Treatment.sole.occurred_at
  end

  test "PUT treatments answers the single object" do
    as_loop :put, "/api/v1/treatments",
            { "eventType" => "Carb Correction", "carbs" => 30,
              "syncIdentifier" => "SYNC-1", "created_at" => "2026-08-21T12:00:00Z" }

    assert_response :success
    assert_kind_of Hash, body, "Loop's modify expects the object back, not a list"
    assert_equal "SYNC-1", body["_id"]
    assert_equal 1, Treatment.count
  end

  test "DELETE treatments/:id by the echoed _id" do
    as_loop :post, "/api/v1/treatments", fixture("loop/treatments")
    id = body.first["_id"]

    as_loop :delete, "/api/v1/treatments/#{CGI.escape(id)}"

    assert_response :success
    assert_equal({ "acknowledged" => true, "deletedCount" => 1 }, body)
    assert_equal 2, Treatment.count
  end

  test "DELETE treatments.json by Trio's find[id][$eq]" do
    as_trio :post, "/api/v1/treatments.json", fixture("trio/treatments")

    as_trio :delete, "/api/v1/treatments.json?find[id][$eq]=6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44"

    assert_equal 1, body["deletedCount"]
    assert_equal 1, Treatment.count
  end

  test "DELETE treatments.json by find[created_at][$eq]" do
    as_loop :post, "/api/v1/treatments", fixture("loop/treatments")

    as_loop :delete, "/api/v1/treatments?find[created_at][$eq]=2026-08-21T18:30:00Z"

    assert_equal 1, body["deletedCount"]
    assert_equal 2, Treatment.count
  end

  test "a DELETE that matches nothing is never a mass delete" do
    as_trio :post, "/api/v1/treatments.json", fixture("trio/treatments")

    as_trio :delete, "/api/v1/treatments.json?find[enteredBy]=Trio"

    assert_equal 0, body["deletedCount"]
    assert_equal 2, Treatment.count
  end

  test "DELETE entries.json with Trio's $or shape" do
    as_trio :post, "/api/v1/entries.json", fixture("trio/entries")

    as_trio :delete, "/api/v1/entries.json?find[$or][0][id][$eq]=nope" \
                     "&find[$or][1][dateString][$eq]=2026-08-21T09:15:00.000Z"

    assert_equal 1, body["deletedCount"]
    assert_equal [ 131 ], GlucoseReading.pluck(:value_mgdl)
  end

  test "GET treatments.json answers the loop's own carbs" do
    as_loop :post, "/api/v1/treatments", fixture("loop/treatments")

    as_loop :get, "/api/v1/treatments?find[carbs][$exists]=true&find[created_at][$gt]=2026-08-21T00:00:00Z"

    assert_response :success
    assert_equal 1, body.length
    assert_equal 30.0, body.first["carbs"]
    assert_equal "A1B2C3D4-5566-7788-99AA-BBCCDDEEFF00", body.first["_id"]
  end

  test "GET treatments.json by eventType and duration" do
    as_trio :post, "/api/v1/treatments.json", fixture("trio/treatments")

    as_trio :get, "/api/v1/treatments.json?find[eventType]=Temporary+Target&find[duration][$exists]=true"

    assert_equal 1, body.length
    assert_equal "Temporary Target", body.first["eventType"]
  end

  # An adjustment's `label` is the preset's name, not its eventType (SPEC
  # §3.5), so the filter has to read the document. Trio downloads its own
  # treatments back with exactly this query.
  test "GET treatments.json by eventType finds an override named after its preset" do
    as_trio :post, "/api/v1/treatments.json",
            [ { "eventType" => "Exercise", "duration" => 240, "notes" => "Charging",
                "enteredBy" => "Trio", "created_at" => "2026-08-21T10:00:00.000Z" } ]
    assert_equal "Charging", Treatment.sole.label

    as_trio :get, "/api/v1/treatments.json?find[eventType]=Exercise"

    assert_equal 1, body.length
    assert_equal "Exercise", body.first["eventType"]
    assert_equal "Charging", body.first["notes"], "the document comes back verbatim"
  end

  # ---- devicestatus and profile ---------------------------------------

  test "POST devicestatus.json single Trio object stamps created_at and lights the loop" do
    as_trio :post, "/api/v1/devicestatus.json", fixture("trio/devicestatus")

    assert_response :success
    assert_equal 1, body.length
    assert body.first["_id"].present?
    assert_equal "2026-08-21T12:30:00.000Z", body.first["created_at"]
    assert_predicate Beacon::LoopLight.current, :green?
    assert_equal 1, DeviceStatusDocument.count
  end

  test "POST devicestatus with a Loop array" do
    one = fixture("loop/devicestatus").first
    batch = (0..2).map do |i|
      at = (Time.utc(2026, 8, 21, 12, 6) - (i * 5).minutes).iso8601
      one.deep_merge("created_at" => at, "loop" => { "iob" => { "iob" => 1.85 - i } })
    end

    as_loop :post, "/api/v1/devicestatus", batch

    assert_response :success
    assert_equal 3, body.length
    assert_equal 3, OnBoardSample.count
    assert_equal 3, DeviceStatusDocument.count
    assert_in_delta 1.85, OnBoardSample.order(:sampled_at).last.iob, 0.0001
  end

  test "an accepted upload bumps last_upload_at and device" do
    as_trio :post, "/api/v1/devicestatus.json", fixture("trio/devicestatus")

    @credential.reload
    assert_equal "Trio", @credential.last_upload_device
    assert_equal NOW, @credential.last_upload_at
  end

  test "POST profile.json single Trio object answers 200 with an array" do
    as_trio :post, "/api/v1/profile.json", fixture("trio/profile")

    assert_response :success
    assert_kind_of Array, body, "Trio needs exactly 200 and reads nothing else"
    assert_equal 1, BasalProfile.count
  end

  test "PUT profile answers the object" do
    as_loop :put, "/api/v1/profile", fixture("loop/profile").first

    assert_response :success
    assert_kind_of Hash, body
    assert_equal 1, BasalProfile.count
  end

  test "GET profile.json answers the newest whole document" do
    as_trio :post, "/api/v1/profile.json", fixture("trio/profile")

    as_trio :get, "/api/v1/profile.json?count=1"

    assert_equal 1, body.length
    assert_equal 9, body.first.dig("store", "default", "carbratio", 0, "value")
    assert body.first["_id"].present?
    assert body.first["created_at"].present?
  end

  test "GET profile/current is one object" do
    as_trio :post, "/api/v1/profile.json", fixture("trio/profile")

    as_trio :get, "/api/v1/profile/current.json"

    assert_kind_of Hash, body
    assert_equal "mg/dl", body["units"]
  end

  test "GET profile/current is null when there is none" do
    as_trio :get, "/api/v1/profile/current.json"

    assert_response :success
    assert_nil body
  end

  # ---- the handshake ---------------------------------------------------

  test "GET status.json carries units and thresholds" do
    as_trio :get, "/api/v1/status.json"

    assert_response :success
    assert_equal "Diaberry", body["name"]
    assert_equal "mmol", body.dig("settings", "units")
    assert_equal 180, body.dig("settings", "thresholds", "bgTargetTop")
  end

  test "experiments/test is 200 and verifyauth is Nightscout-shaped" do
    as_loop :get, "/api/v1/experiments/test"

    assert_response :success
    assert_equal({ "status" => 200, "message" => "OK" }, body)

    as_loop :get, "/api/v1/verifyauth"

    assert_equal 200, body["status"]
    assert body.dig("message", "canRead")
    assert body.dig("message", "canWrite")
    assert_not body.dig("message", "isAdmin")
  end

  # ---- the edges -------------------------------------------------------

  test "unknown paths under api are 404 JSON" do
    as_trio :get, "/api/v1/pebble"

    assert_response :not_found
    assert_equal({ "status" => 404, "message" => "Not Found" }, body)
  end

  test "a body over two megabytes is 413" do
    post "/api/v1/entries.json", params: ("x" * 2.1.megabytes.to_i),
         headers: header(Digest::SHA1.hexdigest(@password))

    assert_response :content_too_large
  end

  test "a body that is not JSON is 400" do
    as_trio_raw :post, "/api/v1/entries.json", "{not json"

    assert_response :bad_request
    assert_equal({ "status" => 400, "message" => "Bad Request" }, body)
  end

  # NightscoutKit reads profiles from the **plural** path, with a startDate
  # window (`NightscoutClient.swift`, `fetchProfiles`), where it writes them to
  # the singular one. Loop and every follower built on that kit ask this way.
  test "Loop reads profiles from the plural path, with its startDate window" do
    BasalProfile.create!(starts_at: NOW - 1.day, source_uid: "p-1",
                         schedule: [ { "minutes" => 0, "rate" => 0.8 } ],
                         document: { "defaultProfile" => "Default",
                                     "store" => { "Default" => { "basal" => [] } } })

    as_trio :get, "/api/v1/profiles.json?find[startDate][$gte]=#{(NOW - 7.days).iso8601}" \
                  "&find[startDate][$lte]=#{NOW.iso8601}&count=400"

    assert_response :success
    assert_equal 1, body.length
    assert_equal "Default", body.first["defaultProfile"]
  end

  # ---- the handshake (SPEC §5.13) --------------------------------------

  test "the v2 handshake takes the password as a person typed it" do
    get "/api/v2/authorization/request/#{@password}"

    assert_response :success
    assert_equal %w[exp iat permissionGroups sub token], body.keys.sort
    assert_equal @password, body["token"]
    assert_equal "uploader", body["sub"]
    assert_equal [ [ "*" ] ], body["permissionGroups"]
    assert_equal NOW.to_i, body["iat"]
    assert_equal((NOW + 8.hours).to_i, body["exp"])
  end

  test "the v2 handshake takes the hashed form a client sends in api-secret" do
    get "/api/v2/authorization/request/#{Digest::SHA1.hexdigest(@password)}"

    assert_response :success

    get "/api/v2/authorization/request/#{Digest::SHA512.hexdigest(@password)}"

    assert_response :success
  end

  test "a wrong password is Nightscout's own 401, and costs the address" do
    get "/api/v2/authorization/request/nonsense"

    assert_response :unauthorized
    assert_equal({ "status" => 401, "message" => "Unauthorized", "description" => "Invalid/Missing" },
                 body)

    9.times { get "/api/v2/authorization/request/nonsense" }

    get "/api/v1/status.json", headers: header(Digest::SHA1.hexdigest(@password))
    assert_response :too_many_requests
  end

  test "the handshake is shut in Sidecar, like the rest of the door" do
    @user.update!(source_mode: "sidecar")

    get "/api/v2/authorization/request/#{@password}"

    assert_response :unauthorized
  end

  test "the password never reaches the log through the handshake path" do
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)

    get "/api/v2/authorization/request/#{@password}"

    assert_no_match(/#{Regexp.escape(@password)}/, captured.string)
    assert_match(/auth_token=\[FILTERED\]/, captured.string)
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  test "every response is no-store and JSON whatever Accept says" do
    get "/api/v1/status.json", headers: header(Digest::SHA1.hexdigest(@password)).merge("HTTP_ACCEPT" => "*/*")

    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_match(%r{application/json}, response.headers["Content-Type"])
  end

  private

  def body = @body ||= response.body.presence && JSON.parse(response.body)

  def header(secret) = { "HTTP_API_SECRET" => secret, "CONTENT_TYPE" => "application/json" }

  def as_trio(verb, path, payload = nil)
    as_trio_raw(verb, path, payload && payload.to_json)
  end

  def as_trio_raw(verb, path, raw)
    @body = nil
    send(verb, path, params: raw, headers: header(Digest::SHA1.hexdigest(@password)))
  end

  # Loop never sends `.json` and always asks for JSON back.
  def as_loop(verb, path, payload = nil)
    @body = nil
    send(verb, path, params: payload && payload.to_json,
         headers: header(Digest::SHA1.hexdigest(@password)).merge("HTTP_ACCEPT" => "application/json"))
  end

  def fixture(name)
    JSON.parse(Rails.root.join("test/fixtures/files/beacon/#{name}.json").read)
  end
end
