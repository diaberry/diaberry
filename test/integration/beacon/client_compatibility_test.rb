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

  # AndroidAPS's NSClientV3 plugin, from `NightscoutRemoteService.kt` and the
  # client that calls it. Its whole conversation in order, because the pieces
  # only work together: the handshake mints the Bearer, `status` decides
  # whether it may write at all, and `lastModified` decides what it asks for.
  #
  # Read from source on 2026-09-01 and **never yet sent by a phone** —
  # `BEACON-DATA.md` items 26 onwards are what would change that.
  test "AndroidAPS uploads and syncs exactly as its source says" do
    # 1. The opening move: an empty Bearer, the 401 it expects, the handshake.
    post "/api/v3/entries", params: entry.to_json,
         headers: { "HTTP_AUTHORIZATION" => "Bearer ", "CONTENT_TYPE" => "application/json" }
    assert_response :unauthorized
    refute_match(/Date header out of tolerance/, response.body,
                 "that string makes the client give up for good")

    reset_body
    get "/api/v2/authorization/request/#{@password}"
    assert_response :success
    bearer = body["token"]
    assert_equal @password, bearer

    # 2. The gate. It will not upload a collection it is not told it may write.
    aaps :get, "/api/v3/status"
    assert_response :success
    assert_equal %w[crud], body["result"]["apiPermissions"].values.uniq
    assert_equal "15.0.3", body["result"]["version"]

    aaps :get, "/api/v3/lastModified"
    assert_response :success
    assert_equal 0, body["result"]["collections"]["treatments"]

    # 3. One document per request, and a **bare** answer carrying `identifier` —
    # an envelope leaves it null and the record uploads again for ever.
    aaps :post, "/api/v3/entries", entry
    assert_response :created
    assert_equal "sgv-#{NOW.to_i}", body["identifier"]
    assert_nil body["result"], "a create is bare, only a GET is enveloped"

    aaps :post, "/api/v3/treatments", temp_basal
    assert_response :created
    assert_equal "AAPS-TB-1", body["identifier"]
    assert_equal "temp_basal", Treatment.find_by(source_uid: "AAPS-TB-1").kind

    aaps :post, "/api/v3/treatments", smb
    assert_response :created
    assert_equal "smb", Treatment.find_by(source_uid: "AAPS-SMB-1").kind

    # The same document again is a deduplication, not a second row.
    aaps :post, "/api/v3/treatments", smb
    assert_response :success
    assert_equal true, body["isDeduplication"]
    assert_equal "AAPS-SMB-1", body["deduplicatedIdentifier"]

    # 4. An edit, then a delete. 2xx and 404 are both success to this client.
    aaps :patch, "/api/v3/treatments/AAPS-TB-1", temp_basal.merge("rate" => 1.4)
    assert_response :success
    assert_in_delta 1.4, Treatment.find_by(source_uid: "AAPS-TB-1").rate, 0.001

    aaps :delete, "/api/v3/treatments/AAPS-TB-1"
    assert_response :success
    assert_nil Treatment.find_by(source_uid: "AAPS-TB-1")

    aaps :delete, "/api/v3/treatments/AAPS-TB-1"
    assert_response :not_found

    # 5. The on-board lane is the loop's own numbers, read where AAPS puts them.
    aaps :post, "/api/v3/devicestatus", devicestatus
    assert_response :created
    sample = OnBoardSample.sole
    assert_in_delta 2.1, sample.iob, 0.001
    assert_in_delta 0.6, sample.basal_iob, 0.001
    assert_in_delta 34.0, sample.cob, 0.001
    assert_equal 1, DeviceStatusDocument.count, "the ring buffer holds one row per document"

    aaps :post, "/api/v3/profile", profile_store
    assert_response :created
    assert_equal 0.85, BasalProfile.find_by(source_uid: "AAPS-PROFILE-1").schedule.first["rate"]

    # 6. The download half, and the checkpoint it pages by.
    aaps :get, "/api/v3/entries/history/0"
    assert_response :success
    # Everything the server has touched, oldest touch first - the two seeded
    # readings and then the one this test uploaded.
    assert_equal 3, body["result"].length
    assert_equal 142, body["result"].last["sgv"]
    checkpoint = response.headers["ETag"]
    assert_match(%r{\AW/"\d+"\z}, checkpoint, "parsed positionally, substring(3, len - 1)")

    aaps :get, "/api/v3/entries/history/#{checkpoint[3..-2]}"
    assert_equal [], body["result"], "the checkpoint moves past its own page"

    aaps :get, "/api/v3/food?limit=1000"
    assert_equal({ "status" => 200, "result" => [] }, body)

    # The second round's first-load profile read. AAPS calls `toLong()` on this
    # answer's `ETag` too, and without one of Diaberry's own the header was
    # Rack::ETag's MD5 - the parse threw, the round ended before the upload
    # worker, and the phone never uploaded again (2026-09-12).
    aaps :get, "/api/v3/profile?sort$desc=date&limit=1"
    assert_response :success
    assert_equal "AAPS-PROFILE-1", body["result"].sole["identifier"]
    assert_match(%r{\AW/"\d+"\z}, response.headers["ETag"], "parsed with toLong()")
    assert_equal (BasalProfile.sole.updated_at.to_r * 1000).ceil, response.headers["ETag"][3..-2].to_i,
                 "the checkpoint is the newest row's own updated_at"

    # And nothing this door answers may carry a letter where a number is read.
    %w[/api/v3/status /api/v3/lastModified /api/v3/entries?sort$desc=date&type=sgv
       /api/v3/treatments?sort=created_at&created_at$gt=2026-01-01T00:00:00.000Z&limit=500].each do |path|
      aaps :get, path
      assert_match(%r{\AW/"\d+"\z}, response.headers["ETag"], path)
    end

    # 7. And the two things about the root that must not move.
    reset_body
    get "/api/v3/version", headers: { "HTTP_AUTHORIZATION" => "Bearer #{bearer}" }
    assert_response :not_found, "nightguard's v1 fallback reads this 404"

    reset_body
    get "/api/v3/entries?token=#{@token}"
    assert_response :unauthorized, "root v3 is the uploader's door, not a follower's"

    @user.update!(source_mode: "sidecar")
    aaps :get, "/api/v3/status"
    assert_response :unauthorized, "shut, not absent"
  end

  # Loop's first day, in the shapes NightscoutKit builds (`dictionaryRepresentation`
  # of GlucoseEntry, the treatment classes, DeviceStatus and ProfileSet, read
  # 2026-09-12 from NightscoutKit @ main 4ec9fd1 and NightscoutService @ dev
  # 8cd05a3). No phone has sent these; this is the closest thing until one does.
  test "Loop's first day, request by request, in NightscoutKit's own shapes" do
    # checkAuth: needs a 200 and nothing else; a wrong secret must be a 401.
    aid_get :get, "/api/v1/experiments/test"
    assert_response :success
    reset_body
    get "/api/v1/experiments/test", headers: { "HTTP_API_SECRET" => Digest::SHA1.hexdigest("wrong") }
    assert_response :unauthorized

    # Entries: floats everywhere, `date` in ms with a fraction, an `mbg` in the
    # same batch. Every echoed object needs a string `_id`; the batch length
    # must match.
    aid :post, "/api/v1/entries",
        [ { "date" => ms(NOW) + 0.456, "dateString" => NOW.iso8601(3), "device" => "Dexcom G7 DXCM01",
            "type" => "sgv", "sgv" => 112.0, "trend" => 4, "direction" => "Flat",
            "trendRate" => 0.3, "isCalibration" => false },
          { "date" => ms(NOW - 10.minutes).to_f, "dateString" => (NOW - 10.minutes).iso8601(3),
            "device" => "loop://iPhone", "type" => "mbg", "mbg" => 95.0, "isCalibration" => false } ]
    assert_response :success
    assert_equal 2, body.length
    assert body.all? { it["_id"].is_a?(String) }, "postToNS reads a string _id off every object"
    assert_equal 112, GlucoseReading.find_by(source_uid: "sgv-#{NOW.to_i}").value_mgdl
    assert_equal 3, GlucoseReading.count, "the fingerstick is echoed and not stored"

    # Treatments: one batch of everything Loop's service produces.
    override_id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
    batch = [
      loop_bolus("BOLUS-HAND", 2.0, automatic: false),
      loop_bolus("BOLUS-AUTO", 0.35, automatic: true),
      loop_temp_basal("TB-1", rate: 1.2, minutes: 30.0),
      loop_temp_basal("TB-SUSPEND", rate: 0.0, minutes: 30.0, reason: "suspend"),
      { "created_at" => NOW.iso8601(3), "timestamp" => NOW.iso8601(3), "enteredBy" => "loop://iPhone",
        "eventType" => "Carb Correction", "syncIdentifier" => "CARB-1", "carbs" => 45,
        "absorptionTime" => 180.0, "foodType" => "🍕", "userEnteredAt" => NOW.iso8601(3) },
      { "created_at" => (NOW - 1.hour).iso8601(3), "timestamp" => (NOW - 1.hour).iso8601(3),
        "enteredBy" => "loop://iPhone", "eventType" => "Sensor Start", "notes" => "SensorID: 8ABC12" },
      { "created_at" => (NOW - 2.hours).iso8601(3), "timestamp" => (NOW - 2.hours).iso8601(3),
        "enteredBy" => "loop://iPhone", "eventType" => "Site Change", "notes" => "Pod change" },
      { "created_at" => (NOW - 3.hours).iso8601(3), "timestamp" => (NOW - 3.hours).iso8601(3),
        "enteredBy" => "loop://iPhone", "eventType" => "Note", "notes" => "Pod expires in 4 hours" },
      { "created_at" => NOW.iso8601(3), "timestamp" => NOW.iso8601(3), "enteredBy" => "Loop",
        "_id" => override_id, "eventType" => "Temporary Override", "duration" => 60.0,
        "reason" => "🏃 Running", "insulinNeedsScaleFactor" => 0.8, "correctionRange" => [ 140.0, 160.0 ] }
    ]
    aid :post, "/api/v1/treatments", batch
    assert_response :success
    assert_equal batch.length, body.length
    assert body.all? { it["_id"].is_a?(String) }
    carb_id = body[4]["_id"]

    assert_equal "bolus", Treatment.find_by(source_uid: "BOLUS-HAND").kind, "automatic: false is believed"
    assert_equal "smb", Treatment.find_by(source_uid: "BOLUS-AUTO").kind
    assert_equal %w[temp_basal], Treatment.where(source_uid: %w[TB-1 TB-SUSPEND]).pluck(:kind).uniq
    assert Treatment.where(source_uid: %w[TB-1 TB-SUSPEND]).all?(&:automatic)
    assert_in_delta 0.0, Treatment.find_by(source_uid: "TB-SUSPEND").rate, 0.001
    assert_equal 45.0, Treatment.find_by(source_uid: "CARB-1").carbs
    assert_equal "sensor_start", Treatment.where(kind: "sensor_start").sole.kind
    assert_equal 1, Treatment.where(kind: "site_change").count
    assert_equal 1, Treatment.where(kind: "note").count
    assert_equal "override", Treatment.find_by(source_uid: override_id).kind
    assert_equal 60.0, Treatment.find_by(source_uid: override_id).duration_min

    # A temp basal is never PUT: Loop re-POSTs it with the same syncIdentifier
    # when it is cut short. One row, the final duration.
    aid :post, "/api/v1/treatments", [ loop_temp_basal("TB-1", rate: 1.2, minutes: 12.0) ]
    assert_response :success
    assert_equal 1, Treatment.where(source_uid: "TB-1").count
    assert_equal 12.0, Treatment.find_by(source_uid: "TB-1").duration_min

    # Carbs are the one thing Loop PUTs, with the `_id` it was handed; deletes
    # go to `/treatments/<that _id>`.
    aid :put, "/api/v1/treatments",
        { "_id" => carb_id, "created_at" => NOW.iso8601(3), "timestamp" => NOW.iso8601(3),
          "enteredBy" => "loop://iPhone", "eventType" => "Carb Correction", "syncIdentifier" => "CARB-1",
          "carbs" => 60, "absorptionTime" => 180.0 }
    assert_response :success
    assert_equal 1, Treatment.where(kind: "carbs").count
    assert_equal 60.0, Treatment.find_by(source_uid: "CARB-1").carbs
    aid_get :delete, "/api/v1/treatments/#{carb_id}"
    assert_response :success
    assert_equal 0, Treatment.where(kind: "carbs").count

    # An override ended early: DELETE by the UUID Loop chose, then a re-POST.
    aid_get :delete, "/api/v1/treatments/#{override_id}"
    assert_response :success
    assert_nil Treatment.find_by(source_uid: override_id)
    aid :post, "/api/v1/treatments", [ batch.last.merge("duration" => 23.0) ]
    assert_response :success
    assert_equal 23.0, Treatment.find_by(source_uid: override_id).duration_min

    # Devicestatus, as `StoredDosingDecision.deviceStatus` builds it.
    aid :post, "/api/v1/devicestatus", [ loop_devicestatus ]
    assert_response :success
    assert body.first["_id"].is_a?(String)
    sample = OnBoardSample.sole
    assert_in_delta 1.25, sample.iob, 0.001
    assert_in_delta 20.0, sample.cob, 0.001
    assert_nil sample.basal_iob, "current Loop sends no basaliob, and none is derived"
    aid_get :get, "/api/v1/devicestatus.json?count=1"
    assert_equal 3600.0, body.first["override"]["duration"], "relayed to followers verbatim"
    assert_equal 8, body.first["loop"]["predicted"]["values"].length

    # The profile: POST as `uploadProfiles` sends it, PUT as `updateProfile`
    # does, then the two reads the therapy-settings import makes.
    aid :post, "/api/v1/profile", [ loop_profile_set ]
    assert_response :success
    profile_id = body.first["_id"]
    assert profile_id.is_a?(String)
    assert_equal 1, BasalProfile.count
    assert_in_delta 0.85, BasalProfile.sole.schedule.first["rate"], 0.001

    aid :put, "/api/v1/profile", loop_profile_set.merge("_id" => profile_id)
    assert_response :success
    assert_equal 1, BasalProfile.count, "a PUT with our _id edits, it does not add"

    aid_get :get, "/api/v1/profile/current"
    assert_response :success
    assert_equal "ETC/GMT-2", body["store"]["Default"]["timezone"], "handed back as uploaded"
    assert_equal true, body["loopSettings"]["dosingEnabled"]
    assert body["_id"].is_a?(String), "ProfileSet(rawValue:) requires _id"

    aid_get :get, "/api/v1/profiles?find[startDate][$gte]=#{(NOW - 1.day).iso8601}" \
                  "&find[startDate][$lte]=#{(NOW + 1.day).iso8601}&count=1"
    assert_response :success
    assert_equal 1, body.length
  end

  # AAPS pages a delta by `updated_at > checkpoint`, 500 at a time, and takes
  # the checkpoint off the page's ETag. SQLite stamps every row of one upsert
  # with the same millisecond, so a page cut inside such a batch would skip
  # the rest of the batch for good. A page never splits a millisecond.
  test "AndroidAPS's delta pages never lose a row of a big import" do
    notes = (1..1_150).map do |i|
      { "eventType" => "Note", "notes" => "n#{i}", "enteredBy" => "Trio",
        "created_at" => (NOW - i.minutes).iso8601(3), "id" => "IMPORT-#{i}" }
    end
    aid :post, "/api/v1/treatments", notes
    assert_response :success
    assert_equal 1_150, Treatment.count

    # 300 a page against 500-row import chunks: a page that split a millisecond
    # would hand back 300 of the 500 and a checkpoint past the other 200.
    seen = []
    checkpoint = 0
    12.times do
      aaps :get, "/api/v3/treatments/history/#{checkpoint}?limit=300"
      assert_response :success
      page = body["result"].map { it["identifier"] }
      break if page.empty?
      seen.concat(page)
      checkpoint = response.headers["ETag"][3..-2].to_i
    end
    assert_equal 1_150, seen.uniq.length, "every row reached the phone exactly once"
    assert_equal seen.length, seen.uniq.length
  end

  # The other half of that: two imports **inside** one millisecond. 0.4ms is an
  # ordinary gap between two `upsert_all` calls, and the stamps are planted here
  # rather than raced for — the test above spaced its chunks 35ms apart on a
  # laptop and saw nothing, and landed them close enough together on CI to fail
  # on the first run it ever had.
  #
  # The top-up that keeps a page from splitting a millisecond used to ask only
  # about the millisecond, so the second page's window reached back over the
  # first page and handed the phone 600 rows it already had. Nothing was lost;
  # everything came twice, which on a busy uploader is the same sync for ever.
  test "AndroidAPS's delta pages send nothing twice when two imports share a millisecond" do
    notes = ->(range) do
      range.map do |i|
        { "eventType" => "Note", "notes" => "n#{i}", "enteredBy" => "Trio",
          "created_at" => (NOW - i.minutes).iso8601(3), "id" => "IMPORT-#{i}" }
      end
    end
    aid :post, "/api/v1/treatments", notes.call(1..600)
    assert_response :success
    aid :post, "/api/v1/treatments", notes.call(601..1_150)
    assert_response :success
    assert_equal 1_150, Treatment.count

    inside_one_millisecond = Time.utc(2026, 8, 21, 12, 0) + Rational(363, 1_000)
    ids = Treatment.order(:id).pluck(:id)
    Treatment.where(id: ids.first(600)).update_all(updated_at: inside_one_millisecond)
    Treatment.where(id: ids.drop(600))
             .update_all(updated_at: inside_one_millisecond + Rational(4, 10_000))

    seen = []
    checkpoint = 0
    12.times do
      aaps :get, "/api/v3/treatments/history/#{checkpoint}?limit=300"
      assert_response :success
      page = body["result"].map { it["identifier"] }
      break if page.empty?
      seen.concat(page)
      checkpoint = response.headers["ETag"][3..-2].to_i
    end

    assert_equal 1_150, seen.uniq.length, "a row went missing"
    assert_equal seen.length, seen.uniq.length, "a row the phone already had came again"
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

    # And not through the v3 one either, however the token is offered.
    reset_body
    post "/api/v3/entries?token=#{@token}", params: "{}",
         headers: { "CONTENT_TYPE" => "application/json" }
    assert_response :unauthorized

    reset_body
    post "/api/v3/entries", params: "{}",
         headers: { "HTTP_AUTHORIZATION" => "Bearer #{@token}",
                    "CONTENT_TYPE" => "application/json" }
    assert_response :unauthorized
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

  # AAPS puts the password in a Bearer, because the handshake handed it back.
  def aaps(verb, path, payload = nil)
    reset_body
    send(verb, path, params: payload && payload.to_json,
         headers: { "HTTP_AUTHORIZATION" => "Bearer #{@password}",
                    "CONTENT_TYPE" => "application/json" })
  end

  def entry
    { "type" => "sgv", "sgv" => 142, "date" => ms(NOW), "direction" => "Flat",
      "device" => "openaps://samsung SM-G970F", "app" => "AAPS", "utcOffset" => 120 }
  end

  def temp_basal
    { "eventType" => "Temp Basal", "rate" => 0.85, "duration" => 30, "date" => ms(NOW),
      "enteredBy" => "AndroidAPS", "app" => "AAPS", "identifier" => "AAPS-TB-1" }
  end

  def smb
    { "eventType" => "Correction Bolus", "insulin" => 0.25, "type" => "SMB", "isSMB" => true,
      "date" => ms(NOW), "enteredBy" => "AndroidAPS", "app" => "AAPS",
      "identifier" => "AAPS-SMB-1" }
  end

  def devicestatus
    { "_id" => "AAPS-DS-1", "app" => "AAPS", "device" => "openaps://samsung SM-G970F",
      "created_at" => NOW.iso8601, "uploaderBattery" => 84, "isCharging" => false,
      "pump" => { "battery" => { "percent" => 70 }, "reservoir" => 122.5 },
      "openaps" => { "iob" => { "iob" => 2.1, "basaliob" => 0.6 },
                     "suggested" => { "COB" => 34.0, "reason" => "SMB 0.25U" },
                     "enacted" => { "COB" => 34.0, "rate" => 0.85 } },
      "configuration" => { "insulin" => "Rapid-Acting Oref" } }
  end

  def profile_store
    { "_id" => "AAPS-PROFILE-1", "app" => "AAPS", "defaultProfile" => "Adult",
      "startDate" => NOW.iso8601,
      "store" => { "Adult" => { "dia" => 6, "timezone" => "Europe/Oslo", "units" => "mmol",
                                "basal" => [ { "time" => "00:00", "value" => 0.85 } ],
                                "carbratio" => [ { "time" => "00:00", "value" => 9 } ],
                                "sens" => [ { "time" => "00:00", "value" => 2.4 } ] } } }
  end


  # ---- Loop's shapes, from NightscoutKit --------------------------------

  def loop_bolus(sync_id, units, automatic:)
    { "created_at" => NOW.iso8601(3), "timestamp" => NOW.iso8601(3), "enteredBy" => "loop://iPhone",
      "eventType" => "Correction Bolus", "syncIdentifier" => sync_id, "type" => "normal",
      "insulin" => units, "programmed" => units, "unabsorbed" => 0, "duration" => 0.5,
      "automatic" => automatic, "insulinType" => "Humalog" }
  end

  def loop_temp_basal(sync_id, rate:, minutes:, reason: nil)
    { "created_at" => NOW.iso8601(3), "timestamp" => NOW.iso8601(3), "enteredBy" => "loop://iPhone",
      "eventType" => "Temp Basal", "syncIdentifier" => sync_id, "temp" => "absolute",
      "rate" => rate, "absolute" => rate, "duration" => minutes, "amount" => rate * minutes / 60,
      "automatic" => true, "reason" => reason }.compact
  end

  def loop_devicestatus
    at = NOW.iso8601(3)
    { "device" => "loop://iPhone", "created_at" => at,
      "pump" => { "clock" => at, "pumpID" => "1F2E3D", "manufacturer" => "Insulet", "model" => "Dash",
                  "battery" => { "percent" => 100 }, "suspended" => false, "bolusing" => false,
                  "reservoir" => 112.5, "secondsFromGMT" => 7200 },
      "uploader" => { "name" => "iPhone", "timestamp" => at, "battery" => 81, "isCharging" => false },
      "loop" => { "name" => "Loop", "version" => "3.6.2", "timestamp" => at,
                  "iob" => { "timestamp" => at, "iob" => 1.25 },
                  "cob" => { "timestamp" => at, "cob" => 20.0 },
                  "predicted" => { "startDate" => at, "values" => [ 112, 115, 118, 120, 121, 121, 120, 118 ] },
                  "automaticDoseRecommendation" => { "timestamp" => at, "tempBasalAdjustment" => { "rate" => 0.0, "duration" => 30 }, "bolusVolume" => 0 },
                  "recommendedBolus" => 0.0,
                  "enacted" => { "rate" => 0.0, "duration" => 30, "timestamp" => at, "received" => true, "bolusVolume" => 0 } },
      "override" => { "timestamp" => at, "active" => true, "name" => "🏃 Running",
                      "currentCorrectionRange" => { "minValue" => 140, "maxValue" => 160 },
                      "duration" => 3600.0, "multiplier" => 0.8 } }
  end

  def loop_profile_set
    item = ->(value) { { "time" => "00:00", "value" => value, "timeAsSeconds" => 0 } }
    { "defaultProfile" => "Default", "startDate" => NOW.iso8601(3), "mills" => ms(NOW).to_s,
      "units" => "mg/dL", "enteredBy" => "Loop", "isAPNSProduction" => true,
      "loopSettings" => { "dosingEnabled" => true, "overridePresets" => [], "minimumBGGuard" => 75,
                          "maximumBasalRatePerHour" => 5.0, "maximumBolus" => 10.0,
                          "dosingStrategy" => "automaticBolus", "bundleIdentifier" => "com.example.loop" },
      "store" => { "Default" => { "dia" => 6.0, "carbs_hr" => "0", "delay" => "0", "timezone" => "ETC/GMT-2",
                                  "target_low" => [ item.(100) ], "target_high" => [ item.(110) ],
                                  "sens" => [ item.(45) ], "basal" => [ item.(0.85) ],
                                  "carbratio" => [ item.(10) ], "units" => "mg/dL" } } }
  end

  def seed
    GlucoseReading.import([
      { measured_at: NOW - 1.hour, value_mgdl: 131, day: NOW.to_date, source_uid: "sgv-1" },
      { measured_at: NOW - 2.hours, value_mgdl: 126, day: NOW.to_date, source_uid: "sgv-2" }
    ])
  end
end
