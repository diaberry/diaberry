require "test_helper"

# The week after a switch to Default, when both sources are running (SPEC §5.9).
# The same document arrives through the write door and through the sync, with a
# different `_id` on each path, and has to be one row (SPEC §5.6).
class Beacon::OverlapTest < ActionDispatch::IntegrationTest
  URL = "https://mia-cgm.example.com".freeze
  NOW = Time.utc(2026, 8, 21, 20, 0)

  setup do
    @user = create_user(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    @credential, @password = UploadCredential.mint!(claimed: true)
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                                      last_synced_at: 2.hours.ago)
    travel_to NOW
  end

  teardown { travel_back }

  test "a Trio carb entry posted to the door and then fetched from Nightscout is one row" do
    documents = pair("trio_carbs")

    upload "/api/v1/treatments.json", [ documents["direct"] ]
    assert_equal 1, Treatment.count

    sync_returning(treatments: [ documents["through_nightscout"] ])

    assert_equal 1, Treatment.count, "the same carb entry, not two"
    assert_in_delta 42.0, Treatment.sole.carbs, 0.0001
  end

  test "a Loop override arriving both ways is one row" do
    documents = pair("loop_override")

    upload "/api/v1/treatments", [ documents["direct"] ]
    sync_returning(treatments: [ documents["through_nightscout"] ])

    assert_equal 1, Treatment.count
    assert_equal "F0E1D2C3-B4A5-6978-8A9B-0C1D2E3F4A5B", Treatment.sole.source_uid
  end

  test "a Loop carb entry arriving both ways is one row" do
    documents = pair("loop_carbs")

    upload "/api/v1/treatments", [ documents["direct"] ]
    sync_returning(treatments: [ documents["through_nightscout"] ])

    assert_equal 1, Treatment.count
    assert_equal "A1B2C3D4-5566-7788-99AA-BBCCDDEEFF00", Treatment.sole.source_uid
  end

  test "a reading arriving both ways is one row" do
    at = Time.utc(2026, 8, 21, 19, 15)
    direct = { "sgv" => 126, "date" => (at.to_f * 1000).round, "type" => "sgv",
               "dateString" => at.iso8601(3) }
    through_nightscout = direct.merge("_id" => "66c7f0a91b2c3d4e5f6a7b8c")

    upload "/api/v1/entries.json", [ direct ]
    sync_returning(entries: [ through_nightscout ])

    assert_equal 1, GlucoseReading.count
    assert_equal "sgv-#{at.to_i}", GlucoseReading.sole.source_uid
  end

  test "the first upload starts the seven-day overlap, and the sync keeps running inside it" do
    assert_nil @connection.read_until

    upload "/api/v1/entries.json", [ { "sgv" => 126, "date" => (NOW.to_f * 1000).round } ]

    assert_in_delta 7.days.from_now, @connection.reload.read_until, 5
    assert_predicate @connection, :reading?

    sync_returning(entries: [])
    assert_not_nil NightscoutConnection.first, "still reading, so still here"
  end

  private

  def upload(path, documents)
    post path, params: documents.to_json,
         headers: { "HTTP_API_SECRET" => Digest::SHA1.hexdigest(@password),
                    "CONTENT_TYPE" => "application/json" }
    assert_response :success
  end

  def sync_returning(entries: [], treatments: [])
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(body: "{}", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: entries.to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: treatments.to_json, headers: json)

    Nightscout::Sync.new(@connection.reload).run
  end

  def pair(name)
    JSON.parse(Rails.root.join("test/fixtures/files/beacon/overlap/#{name}.json").read)
  end
end
