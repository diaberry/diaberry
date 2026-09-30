require "test_helper"

class Nightscout::BackfillTest < ActiveSupport::TestCase
  URL = "https://mia-cgm.example.com".freeze

  # The walk is windowed off `Time.current`, and the fixtures below are stamped
  # with an absolute date. Left to the real clock the two drift apart: on the
  # day these were written 18 August sat inside the second window, and thirteen
  # days later it had slid past the edge, so pages the walk should have
  # followed were never asked for. Pinning the clock is what makes a test about
  # paging a test about paging. The morning after the fixtures, so 18 August is
  # a finished day in the middle of the first window rather than today.
  NOW = Time.utc(2026, 8, 19, 9).freeze

  setup do
    travel_to NOW
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: "secret", status: "ok")
    Nightscout::Backfill.clear_progress
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
    # Each window also asks the loop what it had on board; devicestatus is
    # kept about a month, so a window of a longer walk answers with nothing.
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)
  end

  test "it walks backwards in seven-day windows until fourteen days are covered" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    # 14 days at 7 days a window is 2 windows
    assert_equal 2, @entry_requests.size
    assert_equal 2, GlucoseReading.count
    assert_equal "ok", @connection.reload.status
    assert_not @connection.empty_source
    assert @connection.last_synced_at.present?
    assert @connection.oldest_data_at.present?
  end

  test "it stops early after three empty windows once it has some data" do
    calls = 0
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do |request|
      calls += 1
      body = calls <= 2 ? [ entry(Time.current - calls.days, 120, "e#{calls}") ].to_json : "[]"
      { body: body, headers: json }
    end
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    # A walk long enough to have something to stop: at fourteen days the tolerance
    # is never reached, because there are only two windows.
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 90).run

    # The first window pages twice for data and once more to confirm there is
    # nothing older, then three empty windows stop the walk.
    assert_equal 6, calls
    assert_equal 2, GlucoseReading.count
  end

  # Some instances cap a page below whatever `count` asks for. Treating a short
  # page as "that is everything" would silently drop the rest of the window.
  test "a server that caps pages below the asked-for size is still walked to the end" do
    newest = Time.utc(2026, 8, 18, 12)
    pages = [
      (0...5).map { |i| entry(newest - i.minutes, 120, "a#{i}") },
      (0...5).map { |i| entry(newest - 1.hour - i.minutes, 130, "b#{i}") },
      (0...5).map { |i| entry(newest - 2.hours - i.minutes, 140, "c#{i}") }
    ]
    served = 0
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do
      page = pages[served]
      served += 1
      { body: (page || []).to_json, headers: json }
    end
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 15, GlucoseReading.count, "every short page should have been followed"
  end

  # A page of nothing but calibrations maps to no rows, but it still has to
  # move the window along rather than ending the walk.
  test "a page with no storable readings still pages onwards" do
    newest = Time.utc(2026, 8, 18, 12)
    responses = [
      { body: [ { "_id" => "cal", "date" => (newest.to_f * 1000).round, "mbg" => 120 } ].to_json, headers: json },
      { body: [ entry(newest - 3.hours, 120, "real") ].to_json, headers: json },
      { body: "[]", headers: json }
    ]
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(*responses)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 1, GlucoseReading.count
    # Keyed on its second, not on the `_id` the fixture gave it (SPEC §5.6).
    assert_equal "sgv-#{(newest - 3.hours).to_i}", GlucoseReading.sole.source_uid
  end

  # Someone whose CGM history is thin but whose pump history is not must not
  # have the walk cut short after three windows.
  test "a window holding treatments but no readings does not count as empty" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    calls = 0
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return do
      calls += 1
      body = calls <= 6 ? [ bolus(Time.current - calls.days, 5.0, "t#{calls}") ].to_json : "[]"
      { body: body, headers: json }
    end

    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 90).run

    # treatments kept the walk alive well past the three-window tolerance
    assert_operator Treatment.count, :>=, 5
    assert_operator calls, :>, 6
  end

  test "a source with no data at all is marked empty" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert @connection.reload.empty_source
    assert_equal 0, GlucoseReading.count
  end

  test "progress is published so the diary can show how far it has got" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    progress = Nightscout::Backfill.progress
    assert_equal "done", progress[:state]
    assert_equal 14, progress[:target]
    assert_not Nightscout::Backfill.running?
  end

  test "a full page is followed by another request for older readings" do
    page = Array.new(Nightscout::Client::PAGE_SIZE) do |i|
      entry(Time.utc(2026, 8, 18, 12) - i.minutes, 120, "full-#{i}")
    end
    responses = [ { body: page.to_json, headers: json }, { body: "[]", headers: json } ]
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(*responses)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal Nightscout::Client::PAGE_SIZE, GlucoseReading.count
  end

  test "day aggregates are built as the windows complete" do
    at = Time.utc(2026, 8, 18, 12)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return({ body: [ entry(at, 120, "one"), entry(at + 5.minutes, 200, "two") ].to_json, headers: json },
                 { body: "[]", headers: json })
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    stat = DayStat.find_by(day: Date.new(2026, 8, 18))
    assert stat.present?
    assert_equal 2, stat.readings_count
    assert_in_delta 50.0, stat.pct_target, 0.001
  end

  test "a wrong secret leaves the connection unauthorized and does not raise" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(status: 401)

    assert_not Nightscout::Backfill.new(@connection, capabilities: standard).run
    assert_equal "unauthorized", @connection.reload.status
    assert @connection.last_error.present?
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  test "an unreachable host leaves the connection unreachable" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_timeout

    assert_not Nightscout::Backfill.new(@connection, capabilities: standard).run
    assert_equal "unreachable", @connection.reload.status
  end

  test "running it twice imports nothing new" do
    at = Time.utc(2026, 8, 18, 12)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return(body: [ entry(at, 120, "same") ].to_json, headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run
    before = GlucoseReading.count
    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal before, GlucoseReading.count
  end

  # ---- what the loop had on board (SPEC §5.8) ----

  test "every window asks the loop what it had on board, once" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    status_requests = []
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do |request|
      status_requests << request.uri.to_s
      { body: "[]", headers: json }
    end

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 2, status_requests.size
    assert status_requests.all? { it.include?("find%5Bcreated_at%5D%5B$gte%5D") },
           "every devicestatus request carries a window"
  end

  # devicestatus is kept about a month; the windows past that answer with
  # nothing, and that must not be read as "this window had no data".
  test "empty devicestatus windows do not stop the walk early" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 2, @entry_requests.size
    assert_equal 0, OnBoardSample.count
  end

  test "the samples a window does hold are imported alongside the readings" do
    at = Time.utc(2026, 8, 18, 12)
    stub_request(:get, %r{#{URL}/api/v1/entries})
      .to_return({ body: [ entry(at, 120, "one") ].to_json, headers: json },
                 { body: "[]", headers: json })
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json})
      .to_return({ body: [ status_doc(at, -0.55, "d1") ].to_json, headers: json },
                 { body: "[]", headers: json })

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 1, OnBoardSample.count
    assert_in_delta(-0.55, OnBoardSample.sole.iob, 0.0001)
  end

  test "a backfill against an instance with no devicestatus still completes" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(status: 404)

    assert Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 2, GlucoseReading.count
    assert_equal "ok", @connection.reload.status
  end

  test "an unexpected crash publishes failed, marks the connection, and re-raises" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_raise(RuntimeError.new("boom"))

    assert_raises(RuntimeError) { Nightscout::Backfill.new(@connection, capabilities: standard).run }

    assert_equal "failed", Nightscout::Backfill.progress[:state]
    assert_not Nightscout::Backfill.running?
    @connection.reload
    assert_equal "unreachable", @connection.status
    assert_match(/will be retried/, @connection.last_error)
  end

  test "the target is a parameter" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 28).run

    assert_equal 4, @entry_requests.size, "28 days at 7 days a window is 4 windows"
    assert_equal 28, Nightscout::Backfill.progress[:target]
  end

  # The Default-mode history import borrows an address and a secret for one
  # walk. When the walk ends they are gone from Diaberry.
  test "forget_after_import destroys the connection when the walk ends" do
    @connection.update!(forget_after_import: true)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)

    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_nil NightscoutConnection.first
  end

  # A walk that failed has nothing to forget yet: the row is what "Check the
  # address" edits.
  test "a failed walk keeps a forget_after_import connection" do
    @connection.update!(forget_after_import: true)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(status: 401)

    assert_not Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal "unauthorized", @connection.reload.status
  end

  # A walk is minutes of waiting on Nightscout, so an erase can land in the
  # middle of any window. What that window fetched must not be written into the
  # diary the erase just emptied, and the progress it cleared must stay
  # cleared (SPEC §6.5).
  test "an erase that lands while a window is on the wire writes nothing afterwards" do
    on_the_wire = 0
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do
      on_the_wire += 1
      Account.erase! if on_the_wire == 1
      { body: [ entry(Time.current - 2.days, 120, "late") ].to_json, headers: json }
    end
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(
      body: [ bolus(Time.current - 2.days, 3.0, "late-b") ].to_json, headers: json
    )

    assert_equal false, Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 90).run

    assert_equal [ 0, 0, 0, 0 ], [ GlucoseReading, Treatment, OnBoardSample, DayStat ].map(&:count)
    assert_nil Nightscout::Backfill.progress, "a walk that is no longer running must not say it is"
    assert_equal 0, NightscoutConnection.count
  end

  test "an erase between two windows stops the walk before it asks for the next" do
    stub_entries_for_every_window
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    on_board_asked = 0
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do
      on_board_asked += 1
      Account.erase! if on_board_asked == 1
      { body: "[]", headers: json }
    end

    assert_equal false, Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 90).run

    assert_equal 1, on_board_asked, "the second window was asked for after the account was gone"
    assert_equal 1, @entry_requests.size
    assert_equal 0, GlucoseReading.count
    assert_nil Nightscout::Backfill.progress
  end

  private

  # A well-behaved instance: the general entries endpoint, working filters.
  def standard = Nightscout::Capabilities.assuming

  def json = { "Content-Type" => "application/json" }

  def entry(at, sgv, id)
    { "_id" => id, "date" => (at.to_f * 1000).round, "sgv" => sgv, "direction" => "Flat" }
  end

  def bolus(at, units, id)
    { "_id" => id, "created_at" => at.utc.iso8601, "eventType" => "Meal Bolus", "insulin" => units }
  end

  def status_doc(at, iob, id)
    { "_id" => id, "device" => "Trio", "created_at" => at.utc.iso8601,
      "openaps" => { "iob" => { "iob" => iob, "basaliob" => -0.2, "bolusiob" => 0.3 },
                     "suggested" => { "COB" => 0 } } }
  end

  def stub_entries_for_every_window
    @entry_requests = []
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do |request|
      @entry_requests << request.uri
      at = Time.current - (@entry_requests.size * 7).days
      { body: [ entry(at, 120, "w#{@entry_requests.size}") ].to_json, headers: json }
    end
  end
end
