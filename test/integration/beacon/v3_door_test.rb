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

  private

  def body = @body ||= response.body.presence && JSON.parse(response.body)

  def aid(verb, path, payload = nil)
    @body = nil
    send(verb, path, params: payload && payload.to_json,
         headers: { "HTTP_AUTHORIZATION" => "Bearer #{@password}",
                    "CONTENT_TYPE" => "application/json" })
  end
end
