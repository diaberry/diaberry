require "test_helper"

# API v3 on the read door (SPEC §5.15).
#
# Every request here is one a real client makes, copied from its source:
# GlucoseBar's `Nightscout.swift` and `GlucoseSource.swift`, and nightguard's
# `NightscoutService.swift`. Nothing is invented.
class Beacon::ReadDoorV3Test < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @share, @token = Share.mint!(name: "Mum", kind: "person")
    travel_to NOW
    seed
  end

  teardown { travel_back }

  # ---- the requests the three apps actually make ------------------------

  test "GlucoseBar's entries request is answered in Nightscout's envelope" do
    fetch "/api/v3/entries?sort$desc=date&fields=sgv,trend,direction,date,identifier&limit=288"

    assert_response :success
    assert_equal 200, body["status"]
    assert_equal [ 131, 126 ], body["result"].map { it["sgv"] }

    document = body["result"].first
    # Its decoder needs these two and treats the rest as optional.
    assert_equal "sgv-1", document["identifier"]
    assert_equal((NOW - 1.hour).to_f * 1000, document["date"])
    assert_equal "Flat", document["direction"]
  end

  test "GlucoseBar's devicestatus request is answered" do
    fetch "/api/v3/devicestatus?sort$desc=created_at&limit=1&skip=0&fields=_all"

    assert_response :success
    assert_equal 1, body["result"].length
    document = body["result"].first
    assert_equal "Trio", document["device"], "the stored document comes back whole"
    assert document["identifier"].present?
    assert_equal Serializers_ms(NOW - 5.minutes), document["mills"]
  end

  test "nightguard's version probe is answered, which is what turns v3 on" do
    fetch "/api/v3/version"

    assert_response :success
    assert_equal 200, body["status"]
    assert_equal Diaberry::VERSION, body["result"]["version"]
    assert body["result"]["apiVersion"].present?
  end

  test "nightguard's bounded entries request is answered" do
    since = ((NOW - 90.minutes).to_f * 1000).round
    fetch "/api/v3/entries?date$gte=#{since}&sort$desc=date&type$in=sgv|mbg&limit=500" \
          "&fields=identifier,_id,date,mills,type,sgv,mbg,direction,units"

    assert_response :success
    assert_equal [ 131 ], body["result"].map { it["sgv"] }
  end

  test "nightguard's treatments request is answered, with eventType in a list" do
    fetch "/api/v3/treatments?created_at$gte=#{(NOW - 1.day).iso8601}" \
          "&eventType$in=Carb Correction|Meal Bolus&sort$desc=created_at&limit=500"

    assert_response :success
    assert_equal [ "Carb Correction" ], body["result"].map { it["eventType"] }
  end

  test "eventType with a single value is answered too" do
    fetch "/api/v3/treatments?eventType$eq=Note&sort$desc=created_at&limit=1"

    assert_response :success
    assert_equal [ "Note" ], body["result"].map { it["eventType"] }
  end

  # ---- the rules that carry over from v1 --------------------------------

  test "limit and skip bound the result" do
    fetch "/api/v3/entries?limit=1"
    assert_equal [ 131 ], body["result"].map { it["sgv"] }

    fetch "/api/v3/entries?limit=1&skip=1"
    assert_equal [ 126 ], body["result"].map { it["sgv"] }
  end

  test "nothing older than seven days is served, whatever is asked for" do
    GlucoseReading.import([ { measured_at: NOW - 30.days, value_mgdl: 200,
                              day: (NOW - 30.days).to_date, source_uid: "sgv-old" } ])

    fetch "/api/v3/entries?limit=1000&date$gte=0"

    assert_equal 2, body["result"].length
  end

  # `units` on an entry wins over the units in `status.json` in nightguard's
  # own reader, so emitting it would show mg/dL to someone who reads mmol/L.
  test "an entry never carries units" do
    fetch "/api/v3/entries"

    assert_not body["result"].first.key?("units"),
               "units on an entry overrides the reader's own setting"
  end

  test "a removed share, a dormant one and Sidecar are all 404" do
    @user.update!(source_mode: "sidecar")
    fetch "/api/v3/entries"
    assert_response :not_found

    @user.update!(source_mode: "default")
    get "/b/wrongwrongwrong1/api/v3/entries"
    assert_response :not_found
  end

  test "v3 is read only" do
    post "/b/#{@token}/api/v3/entries", params: "[]",
         headers: { "CONTENT_TYPE" => "application/json" }

    assert_response :not_found
  end

  # nightguard reads 404 on the version probe as "use v1 instead", and its v1
  # fallback is what makes it work at the root at all (SPEC §5.14). The rest of
  # v3 is served at the root now, for AndroidAPS (§5.16) - which never asks for
  # `version`, so the two reconcile. This is the half that must not move.
  test "the version probe stays absent at the origin root, whoever asks" do
    _credential, password = UploadCredential.mint!(claimed: true)

    [ {}, { "HTTP_API_SECRET" => Digest::SHA1.hexdigest(password) } ].each do |headers|
      get "/api/v3/version", headers: headers

      assert_response :not_found
      assert_equal({ "status" => 404, "message" => "Not Found" }, JSON.parse(response.body))
    end
  end

  # And the rest of root v3 is the **uploader's** door, never a follower's: a
  # share token opens the path-scoped one above and nothing at the root.
  test "root v3 is the uploader's door, and a share token is not a key to it" do
    get "/api/v3/entries?token=#{@token}"

    assert_response :unauthorized
  end

  test "a v3 read stamps the share like any other" do
    assert_predicate @share, :never_fetched?

    fetch "/api/v3/entries"

    assert_equal NOW, @share.reload.first_fetched_at
  end

  private

  def body = @body ||= response.body.presence && JSON.parse(response.body)

  def fetch(path)
    @body = nil
    get "/b/#{@token}#{path}"
  end

  def Serializers_ms(time) = (time.to_f * 1000).round

  def seed
    GlucoseReading.import([
      { measured_at: NOW - 1.hour, value_mgdl: 131, day: NOW.to_date, source_uid: "sgv-1",
        trend: "Flat" },
      { measured_at: NOW - 2.hours, value_mgdl: 126, day: NOW.to_date, source_uid: "sgv-2" }
    ])
    Treatment.import([
      { occurred_at: NOW - 1.hour, day: NOW.to_date, kind: "carbs", carbs: 42.0,
        label: "Carb Correction", source_uid: "UUID-1",
        raw: { "eventType" => "Carb Correction", "carbs" => 42 } },
      { occurred_at: NOW - 90.minutes, day: NOW.to_date, kind: "note", label: "Note",
        source_uid: "UUID-2", raw: { "eventType" => "Note", "notes" => "sensor change" } }
    ])
    DeviceStatusDocument.create!(recorded_at: NOW - 5.minutes, device: "Trio",
                                 source_uid: "ds-1",
                                 document: { "device" => "Trio", "created_at" => (NOW - 5.minutes).iso8601 })
  end
end
