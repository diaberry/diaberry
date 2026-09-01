require "test_helper"

# The v3 write door at the origin root (SPEC §5.16).
#
# Every request here is one `nightscout/AndroidAPS` makes, taken from
# `core/nssdk/networking/NightscoutRemoteService.kt` and the client that calls
# it. Nothing is invented, and nothing here has been sent by a real phone yet -
# `BEACON-DATA.md` items 26+ are the ones that would change that.
class Beacon::V3DoorTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @credential, @password = UploadCredential.mint!(claimed: true)
    travel_to NOW
  end

  teardown { travel_back }

  # ---- the gate ---------------------------------------------------------

  test "status carries all six permissions, every one of them crud" do
    aid :get, "/api/v3/status"

    assert_response :success
    assert_equal 200, body["status"]
    permissions = body["result"]["apiPermissions"]
    assert_equal %w[devicestatus entries food profile settings treatments].sort,
                 permissions.keys.sort
    assert permissions.values.all? { it == "crud" }, "isFull() demands crud on all six"
  end

  test "every field of the status result is present and non-null" do
    aid :get, "/api/v3/status"

    result = body["result"]
    assert_equal "15.0.3", result["version"], "Nightscout's version, not Diaberry's"
    assert_equal "3.0.3", result["apiVersion"]
    assert_equal((NOW.to_f * 1000).round, result["srvDate"])
    assert_equal({ "storage" => "sqlite", "version" => Diaberry::VERSION }, result["storage"])
    assert result.values.none?(&:nil?), "Gson hands Kotlin a null it then trips over"
  end

  test "an empty database answers lastModified with zeroes" do
    aid :get, "/api/v3/lastModified"

    assert_response :success
    assert_equal({ "entries" => 0, "treatments" => 0, "devicestatus" => 0, "profile" => 0 },
                 body["result"]["collections"])
  end

  test "lastModified reports each table's own updated_at in milliseconds" do
    GlucoseReading.import([ { measured_at: NOW, value_mgdl: 120, day: NOW.to_date,
                              source_uid: "sgv-1" } ])

    aid :get, "/api/v3/lastModified"

    collections = body["result"]["collections"]
    assert_equal((GlucoseReading.sole.updated_at.to_f * 1000).round, collections["entries"])
    assert_equal 0, collections["treatments"]
  end

  # ---- the door itself --------------------------------------------------

  test "the Bearer AndroidAPS sends opens it" do
    get "/api/v3/status", headers: { "HTTP_AUTHORIZATION" => "Bearer #{@password}" }

    assert_response :success
  end

  test "no credential is 401, in the v1 door's words" do
    get "/api/v3/status"

    assert_response :unauthorized
    assert_equal({ "status" => 401, "message" => "Unauthorized", "description" => "Invalid/Missing" },
                 body)
  end

  # Shut, not absent: an app still pointed here after a switch back is told its
  # password is no good rather than left believing its readings are landing.
  test "Sidecar answers 401 across the whole of v3" do
    @user.update!(source_mode: "sidecar")

    %w[status lastModified].each do |path|
      @body = nil
      aid :get, "/api/v3/#{path}"
      assert_response :unauthorized, path
    end
  end

  # nightguard's fallback depends on this and nothing else does.
  test "GET version at the root is still 404, without asking for a password" do
    get "/api/v3/version"

    assert_response :not_found
    assert_equal({ "status" => 404, "message" => "Not Found" }, body)
  end

  test "a share token opens nothing here" do
    _share, token = Share.mint!(name: "Mum", kind: "person")

    get "/api/v3/status?token=#{token}"

    assert_response :unauthorized
  end

  # ---- writes -----------------------------------------------------------

  test "a created entry is answered bare, with the identifier it was filed under" do
    aid :post, "/api/v3/entries", entry

    assert_response :created
    assert_equal "sgv-#{NOW.to_i}", body["identifier"]
    assert_equal false, body["isDeduplication"]
    assert_equal((GlucoseReading.sole.updated_at.to_f * 1000).round, body["lastModified"])
    # Bare, not enveloped: an envelope leaves `identifier` null on the phone
    # and the record uploads again forever.
    assert_nil body["result"], "a create answers bare, only a GET is enveloped"
    assert_nil body["status"]
    assert_equal 142, GlucoseReading.sole.value_mgdl
  end

  test "the same entry twice is a deduplication, not a second row" do
    aid :post, "/api/v3/entries", entry
    aid :post, "/api/v3/entries", entry

    assert_response :success
    assert_equal true, body["isDeduplication"]
    assert_equal "sgv-#{NOW.to_i}", body["deduplicatedIdentifier"]
    assert_equal 1, GlucoseReading.count
  end

  # A document with nowhere to go is still answered for: a create without an
  # identifier is retried by AndroidAPS forever.
  test "an mbg fingerstick gets an identifier and no row" do
    aid :post, "/api/v3/entries",
        { "type" => "mbg", "mbg" => 99, "date" => ms(NOW), "app" => "AAPS" }

    assert_response :created
    assert_equal "mbg-#{NOW.to_i}", body["identifier"]
    assert_equal 0, GlucoseReading.count
  end

  test "a treatment is stored and answered with its identifier" do
    aid :post, "/api/v3/treatments",
        { "eventType" => "Temp Basal", "rate" => 0.55, "duration" => 30,
          "date" => ms(NOW), "enteredBy" => "AAPS", "app" => "AAPS",
          "identifier" => "AAPS-TEMP-1" }

    assert_response :created
    assert_equal "AAPS-TEMP-1", body["identifier"]
    treatment = Treatment.sole
    assert_equal "temp_basal", treatment.kind
    assert treatment.automatic, "AAPS is an automated uploader"
  end

  test "an SMB bolus lands as one, on the shape AAPS sends" do
    aid :post, "/api/v3/treatments",
        { "eventType" => "Correction Bolus", "insulin" => 0.3, "type" => "SMB",
          "isSMB" => true, "date" => ms(NOW), "enteredBy" => "AAPS", "app" => "AAPS",
          "identifier" => "AAPS-SMB-1" }

    assert_response :created
    assert_equal "smb", Treatment.sole.kind
  end

  # AAPS carries `date` and may send no `created_at` at all.
  test "a treatment with only a date is filed at that instant" do
    aid :post, "/api/v3/treatments",
        { "eventType" => "Carb Correction", "carbs" => 40, "date" => ms(NOW - 1.hour),
          "app" => "AAPS", "identifier" => "AAPS-CARB-1" }

    assert_response :created
    assert_equal NOW - 1.hour, Treatment.sole.occurred_at
  end

  test "a devicestatus becomes an on-board sample and one ring-buffer row" do
    aid :post, "/api/v3/devicestatus", devicestatus

    assert_response :created
    assert_equal "AAPS-DS-1", body["identifier"]
    sample = OnBoardSample.sole
    assert_in_delta 1.85, sample.iob, 0.001
    assert_in_delta 0.42, sample.basal_iob, 0.001
    assert_in_delta 21.0, sample.cob, 0.001
    assert_equal 1, DeviceStatusDocument.count
    assert_equal "openaps://samsung SM-G970F", DeviceStatusDocument.sole.device
  end

  test "a profile store is stored whole" do
    aid :post, "/api/v3/profile", profile

    assert_response :created
    assert_equal "AAPS-PROFILE-1", body["identifier"]
    stored = BasalProfile.sole
    assert_equal 0.75, stored.schedule.first["rate"]
    assert_equal "Adult", stored.document["defaultProfile"]
  end

  # ---- edits and deletes -------------------------------------------------

  test "a patched treatment keeps its identifier and takes the new value" do
    aid :post, "/api/v3/treatments",
        { "eventType" => "Carb Correction", "carbs" => 40, "date" => ms(NOW),
          "app" => "AAPS", "identifier" => "AAPS-CARB-1" }

    aid :patch, "/api/v3/treatments/AAPS-CARB-1",
        { "eventType" => "Carb Correction", "carbs" => 55, "date" => ms(NOW),
          "app" => "AAPS", "identifier" => "AAPS-CARB-1" }

    assert_response :success
    assert_equal({}, body)
    assert_equal 1, Treatment.count
    assert_in_delta 55.0, Treatment.sole.carbs, 0.001
  end

  test "a patched entry that moves its time leaves no second row behind" do
    aid :post, "/api/v3/entries", entry

    aid :patch, "/api/v3/entries/sgv-#{NOW.to_i}",
        entry.merge("date" => ms(NOW + 5.minutes), "sgv" => 150)

    assert_response :success
    assert_equal 1, GlucoseReading.count
    assert_equal 150, GlucoseReading.sole.value_mgdl
    assert_equal NOW + 5.minutes, GlucoseReading.sole.measured_at
  end

  # 2xx and 404 are both success to AAPS; nothing here invents a 409 or a 410.
  test "patching and deleting something that is not here is 404" do
    aid :patch, "/api/v3/treatments/NOT-HERE", { "carbs" => 5 }
    assert_response :not_found

    aid :delete, "/api/v3/entries/sgv-1"
    assert_response :not_found
  end

  test "a deleted treatment is gone, and deleting it again is 404" do
    aid :post, "/api/v3/treatments",
        { "eventType" => "Note", "notes" => "hi", "date" => ms(NOW),
          "app" => "AAPS", "identifier" => "AAPS-NOTE-1" }

    aid :delete, "/api/v3/treatments/AAPS-NOTE-1"
    assert_response :success
    assert_equal({}, body)
    assert_equal 0, Treatment.count

    aid :delete, "/api/v3/treatments/AAPS-NOTE-1"
    assert_response :not_found
  end

  # AAPS retries once with `utcOffset: 0` when a 400 body names that field, and
  # gives up for good on one that says a field cannot be modified. Neither ever
  # comes from here.
  test "a document with a utcOffset AAPS sent is not an error" do
    aid :post, "/api/v3/entries", entry.merge("utcOffset" => 120, "srvModified" => 1)

    assert_response :created
  end

  test "writes are refused in Sidecar, and the door says so with a 401" do
    @user.update!(source_mode: "sidecar")

    aid :post, "/api/v3/entries", entry

    assert_response :unauthorized
    assert_equal 0, GlucoseReading.count
  end

  private

  def entry
    { "type" => "sgv", "sgv" => 142, "date" => ms(NOW), "direction" => "Flat",
      "device" => "openaps://samsung SM-G970F", "app" => "AAPS" }
  end

  def devicestatus
    { "identifier" => "AAPS-DS-1", "_id" => "AAPS-DS-1", "app" => "AAPS",
      "device" => "openaps://samsung SM-G970F", "created_at" => NOW.iso8601,
      "uploaderBattery" => 84, "isCharging" => false,
      "pump" => { "battery" => { "percent" => 70 }, "reservoir" => 122.5 },
      "openaps" => {
        "iob" => { "iob" => 1.85, "basaliob" => 0.42 },
        "suggested" => { "COB" => 21.0, "reason" => "SMB" },
        "enacted" => { "COB" => 21.0, "rate" => 0.9 }
      } }
  end

  def profile
    { "_id" => "AAPS-PROFILE-1", "app" => "AAPS", "defaultProfile" => "Adult",
      "startDate" => NOW.iso8601, "mills" => ms(NOW),
      "store" => { "Adult" => {
        "dia" => 6, "basal" => [ { "time" => "00:00", "value" => 0.75 },
                                 { "time" => "06:00", "value" => 0.9 } ],
        "carbratio" => [ { "time" => "00:00", "value" => 9 } ],
        "sens" => [ { "time" => "00:00", "value" => 2.4 } ],
        "timezone" => "Europe/Oslo", "units" => "mmol"
      } } }
  end

  def ms(time) = (time.to_f * 1000).round

  def body = @body ||= response.body.presence && JSON.parse(response.body)

  def aid(verb, path, payload = nil)
    @body = nil
    send(verb, path, params: payload && payload.to_json,
         headers: { "HTTP_AUTHORIZATION" => "Bearer #{@password}",
                    "CONTENT_TYPE" => "application/json" })
  end
end
