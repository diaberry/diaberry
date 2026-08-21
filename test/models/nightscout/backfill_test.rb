require "test_helper"

class Nightscout::BackfillTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: "secret", status: "ok")
    Nightscout::Backfill.clear_progress
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
  end

  test "it walks backwards in seven-day windows until ninety days are covered" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run

    # 90 days at 7 days a window is 13 windows
    assert_equal 13, @entry_requests.size
    assert_equal 13, GlucoseReading.count
    assert_equal "ok", @connection.reload.status
    assert_not @connection.empty_source
    assert @connection.last_synced_at.present?
    assert @connection.oldest_data_at.present?
  end

  test "it stops early after three empty windows once it has some data" do
    calls = 0
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return do |request|
      calls += 1
      body = calls <= 2 ? [ entry(Time.current - calls.days, 120, "e#{calls}") ].to_json : "[]"
      { body: body, headers: json }
    end
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run

    # two windows with data, then three empty ones
    assert_equal 5, calls
    assert_equal 2, GlucoseReading.count
  end

  test "a source with no data at all is marked empty" do
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run

    assert @connection.reload.empty_source
    assert_equal 0, GlucoseReading.count
  end

  test "progress is published so the diary can show how far it has got" do
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run

    progress = Nightscout::Backfill.progress
    assert_equal "done", progress[:state]
    assert_equal 90, progress[:target]
    assert_not Nightscout::Backfill.running?
  end

  test "a full page is followed by another request for older readings" do
    page = Array.new(Nightscout::Client::PAGE_SIZE) do |i|
      entry(Time.utc(2026, 8, 18, 12) - i.minutes, 120, "full-#{i}")
    end
    responses = [ { body: page.to_json, headers: json }, { body: "[]", headers: json } ]
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return(*responses)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run

    assert_equal Nightscout::Client::PAGE_SIZE, GlucoseReading.count
  end

  test "day aggregates are built as the windows complete" do
    at = Time.utc(2026, 8, 18, 12)
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json})
      .to_return({ body: [ entry(at, 120, "one"), entry(at + 5.minutes, 200, "two") ].to_json, headers: json },
                 { body: "[]", headers: json })
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run

    stat = DayStat.find_by(day: Date.new(2026, 8, 18))
    assert stat.present?
    assert_equal 2, stat.readings_count
    assert_in_delta 50.0, stat.pct_target, 0.001
  end

  test "a wrong secret leaves the connection unauthorized and does not raise" do
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return(status: 401)

    assert_not Nightscout::Backfill.new(@connection).run
    assert_equal "unauthorized", @connection.reload.status
    assert @connection.last_error.present?
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  test "an unreachable host leaves the connection unreachable" do
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_timeout

    assert_not Nightscout::Backfill.new(@connection).run
    assert_equal "unreachable", @connection.reload.status
  end

  test "running it twice imports nothing new" do
    at = Time.utc(2026, 8, 18, 12)
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json})
      .to_return(body: [ entry(at, 120, "same") ].to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection).run
    before = GlucoseReading.count
    Nightscout::Backfill.new(@connection).run

    assert_equal before, GlucoseReading.count
  end

  private

  def json = { "Content-Type" => "application/json" }

  def entry(at, sgv, id)
    { "_id" => id, "date" => (at.to_f * 1000).round, "sgv" => sgv, "direction" => "Flat" }
  end

  def stub_entries_for_every_window
    @entry_requests = []
    stub_request(:get, %r{#{URL}/api/v1/entries/sgv.json}).to_return do |request|
      @entry_requests << request.uri
      at = Time.current - (@entry_requests.size * 7).days
      { body: [ entry(at, 120, "w#{@entry_requests.size}") ].to_json, headers: json }
    end
  end
end
