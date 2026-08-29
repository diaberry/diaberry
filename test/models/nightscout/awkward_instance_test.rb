require "test_helper"

# A regression test for a real instance: it holds 24 days of readings, ignores
# every find[date] filter, and answers /entries/sgv.json with ten documents no
# matter what. Against the first version of the importer this imported four
# days of data and reported success.
class Nightscout::AwkwardInstanceTest < ActiveSupport::TestCase
  URL = "https://awkward.example.com".freeze

  NEWEST = Time.utc(2026, 8, 21, 11, 36)
  OLDEST = Time.utc(2026, 7, 29, 12, 50)
  INTERVAL = 5.minutes

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: "secret", status: "ok")
    Nightscout::Backfill.clear_progress
    travel_to NEWEST + 10.minutes

    @collection = build_collection
    @first_reading = Time.at(@collection.last["date"] / 1000.0).utc
    stub_the_instance
  end

  teardown { travel_back }

  # A deeper target than the two-week default, because what is under test is
  # whether the walk can reach 24 days of history at all.
  test "it reaches the whole history despite the broken endpoint and ignored filters" do
    assert Nightscout::Backfill.new(@connection, target_days: 90).run

    assert_equal @collection.length, GlucoseReading.count
    assert_equal @first_reading, GlucoseReading.minimum(:measured_at)
    assert_equal NEWEST, GlucoseReading.maximum(:measured_at)
    assert_equal 24, DayStat.count
  end

  test "it detects what this instance can and cannot do" do
    capabilities = Nightscout::Capabilities.detect(
      Nightscout::Client.new(url: URL, secret: "secret", auth_kind: "api_secret")
    )

    assert_equal Nightscout::Client::ENTRIES_PATH, capabilities.entries_path
    assert_not capabilities.entry_dates_filtered?
  end

  test "the connection records how far back the data really goes" do
    Nightscout::Backfill.new(@connection, target_days: 90).run

    assert_equal @first_reading, @connection.reload.oldest_data_at
    assert_not @connection.empty_source
  end

  test "a second run imports nothing new" do
    Nightscout::Backfill.new(@connection).run
    before = GlucoseReading.count

    Nightscout::Backfill.new(@connection).run

    assert_equal before, GlucoseReading.count
  end

  private

  def build_collection
    documents = []
    at = NEWEST
    while at >= OLDEST
      documents << { "_id" => "e#{at.to_i}", "type" => "sgv",
                     "date" => (at.to_f * 1000).round, "sgv" => 120 }
      at -= INTERVAL
    end
    documents
  end

  def stub_the_instance
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    # This instance runs no loop, so the collection is empty rather than
    # absent — the shape an MDI user's Nightscout has.
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)

    # Ten documents, always, whatever was asked for.
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv\.json})
      .to_return(body: @collection.first(10).to_json, headers: json)

    # Honours `count`, ignores every date filter, newest first.
    stub_request(:get, %r{#{URL}/api/v1/entries\.json}).to_return do |request|
      count = CGI.parse(request.uri.query.to_s)["count"].first.to_i
      count = 10 if count.zero?
      { body: @collection.first(count).to_json, headers: json }
    end
  end
end
