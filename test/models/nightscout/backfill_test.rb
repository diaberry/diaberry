require "test_helper"
require_relative "../../support/nightscout_history"

class Nightscout::BackfillTest < ActiveSupport::TestCase
  include NightscoutHistory

  URL = "https://mia-cgm.example.com".freeze

  # The walk is windowed off `Time.current`, and the fixtures below are stamped
  # with an absolute date. Left to the real clock the two drift apart: on the
  # day these were written 18 August sat inside the second window, and thirteen
  # days later it had slid past the edge, so pages the walk should have
  # followed were never asked for. Pinning the clock is what makes a test about
  # paging a test about paging. The morning after the fixtures, so 18 August is
  # a finished day in the middle of the first window rather than today.
  NOW = Time.utc(2026, 8, 19, 9).freeze

  # Where the first window of a walk begun at NOW ends: the walk looks a day
  # past the present, so that readings stamped a little ahead are not missed.
  ANCHOR = (NOW + 1.day).freeze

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

  # ---- asking again, and picking up where it stopped (SPEC §5.4) ----
  #
  # Ten windows, a seventy-day walk. Window 0 is the newest; the instance fails
  # for window 4, which is the fifth.

  test "a request that fails twice and then answers does not stop the walk" do
    stub_entries_for_every_window
    calls = 0
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return do
      calls += 1
      calls <= 2 ? { status: 500 } : { body: "[]", headers: json }
    end

    assert Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert_equal 2, GlucoseReading.count
    assert_equal "done", Nightscout::Backfill.progress[:state]
    assert_equal "ok", @connection.reload.status
    assert_equal [ 2, 6 ], retry_pauses_taken, "two seconds, then six, and no real waiting"
  end

  test "a window the instance will not answer for stops the walk there, with what came before kept" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])

    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes)

    assert_not walk.run
    assert_equal 4, GlucoseReading.count, "windows 0 to 3 are in"
    assert_equal 3, windows_asked.count { |_, to| to == ANCHOR - 28.days }, "three tries at the fifth window, no more"
    assert_equal [ 2, 6 ], retry_pauses_taken
    assert_equal "unreachable", @connection.reload.status

    span = Nightscout::Backfill::Span.for(@connection)
    assert_equal ANCHOR, span.newer
    assert_equal ANCHOR - 28.days, span.older
    assert_equal NOW, span.saved_at
  end

  test "a walk that stopped for want of an answer says it is waiting, not that it failed" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes)

    walk.run

    assert walk.resuming?
    progress = Nightscout::Backfill.progress
    assert_equal "waiting", progress[:state]
    assert_equal 28, progress[:days]
    assert_equal 70, progress[:target]
    assert_equal NOW + 5.minutes, progress[:resume_at]
    assert Nightscout::Backfill.waiting?
    assert_not Nightscout::Backfill.running?, "the live sync is not held off by a walk that is waiting"
  end

  # An ordinary progress line is forgotten after six hours. One that says a try
  # is queued has to outlast the wait, or the screens go back to saying nothing
  # is happening while the walk is only waiting its turn.
  test "the line that says a walk is waiting lasts as long as the wait does" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 12.hours).run

    travel 11.hours do
      assert Nightscout::Backfill.waiting?, "still waiting, long after an ordinary line would be gone"
    end
    travel 19.hours do
      assert_not Nightscout::Backfill.waiting?, "but not for ever: a walk that never came back would stay on screen"
    end
  end

  # "Try now" (SPEC §5.4): the walk is under way from the moment it is pressed,
  # so that a second press, and every screen, see a walk rather than a pause.
  test "trying a waiting walk now makes it a running one and says how far it was asked to go" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run

    assert_equal 70, Nightscout::Backfill.begin_again

    progress = Nightscout::Backfill.progress
    assert_equal "running", progress[:state]
    assert_equal 28, progress[:days], "what is in stays on the line"
    assert_nil progress[:resume_at]
    assert_nil progress[:error]
    assert Nightscout::Backfill.running?
    assert_nil Nightscout::Backfill.begin_again, "a second press finds no waiting walk"
  end

  test "there is nothing to try now when no walk is waiting" do
    assert_nil Nightscout::Backfill.begin_again

    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "failed", days: 0, target: 70 })
    assert_nil Nightscout::Backfill.begin_again
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  # ---- a walk whose process was killed (SPEC §5.4) ----
  #
  # A killed process cannot say it stopped, so the line it left says "running"
  # and nothing takes it down for the six hours it lasts: the live sync stands
  # aside for it and the history buttons say "still bringing history across".
  # A walk touches its line with every window it finishes, so one that has not
  # been touched for a quarter of an hour (what the lock the two jobs share
  # lets a holder go after) belongs to a walk that is gone.

  test "a running line nobody has touched for a quarter of an hour is a walk that is gone" do
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "running", days: 28, target: 70, updated_at: NOW })

    travel 14.minutes do
      assert Nightscout::Backfill.running?, "a slow instance is not a dead walk"
      assert_not Nightscout::Backfill.abandoned?
      assert_equal "running", Nightscout::Backfill.progress[:state]
    end
    travel 16.minutes do
      assert Nightscout::Backfill.abandoned?
      assert_not Nightscout::Backfill.running?, "so the sync is not held off by it"
      assert_nil Nightscout::Backfill.progress, "and no screen goes on saying it is under way"
    end
  end

  test "only a running line can be a walk that is gone" do
    key = Nightscout::Backfill::PROGRESS_KEY
    [ { state: "waiting", resume_at: NOW + 12.hours }, { state: "failed", error: "x" }, { state: "done" } ].each do |line|
      Rails.cache.write(key, { days: 28, target: 70, updated_at: NOW }.merge(line), expires_in: 2.days)

      travel 5.hours do
        assert_not Nightscout::Backfill.abandoned?, "#{line[:state]} is not a walk under way, so it cannot have been left"
        assert_equal line[:state], Nightscout::Backfill.progress[:state]
      end
    end
  end

  test "a line with no time on it is never taken for a walk that is gone" do
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "running", days: 14 })

    travel 1.day do
      assert Nightscout::Backfill.running?
      assert_not Nightscout::Backfill.abandoned?
    end
  end

  test "taking down a walk that is gone returns what it was asked for, and only then" do
    assert_nil Nightscout::Backfill.take_down_abandoned, "nothing to take down"

    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "running", days: 28, target: 70, updated_at: NOW })
    travel 5.minutes do
      assert_nil Nightscout::Backfill.take_down_abandoned, "a walk that is going is left alone"
      assert Nightscout::Backfill.running?
    end
    travel 20.minutes do
      line = Nightscout::Backfill.take_down_abandoned

      assert_equal 70, line[:target]
      assert_nil Rails.cache.read(Nightscout::Backfill::PROGRESS_KEY), "the line itself is gone"
      assert_nil Nightscout::Backfill.take_down_abandoned, "and a second look finds nothing"
    end
  end

  test "with no resume to offer, the same stop is a failure, as it always was" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70)

    walk.run

    assert_not walk.resuming?
    assert_equal "failed", Nightscout::Backfill.progress[:state]
    assert_not Nightscout::Backfill.waiting?
    assert Nightscout::Backfill::Span.for(@connection), "and the place it got to is still kept"
  end

  test "running it again carries on from the saved place and asks for nothing it has" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run
    serve_history(url: URL, anchor: ANCHOR)

    assert Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_equal 6, windows_asked.size, "windows 4 to 9"
    assert windows_asked.all? { |_, to| to <= ANCHOR - 28.days + 1.minute }, "nothing newer than the place it got to"
    assert_equal 10, GlucoseReading.count
    assert_equal "done", Nightscout::Backfill.progress[:state]
    assert_equal 70, Nightscout::Backfill.progress[:days]
    assert_not @connection.reload.empty_source
    assert_nil Nightscout::Backfill::Span.for(@connection), "finished: nothing left to resume"
    assert_nil @connection.backfill_span
  end

  # A walk that finds nothing in the stretch it resumes would, counting only
  # its own run, say the source was empty — about someone whose last four weeks
  # came across fine.
  test "a resumed walk that finds only empty old windows does not call the source empty" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ], empty_from: 4)
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run
    serve_history(url: URL, anchor: ANCHOR, empty_from: 4)

    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_equal 4, GlucoseReading.count
    assert_equal "ok", @connection.reload.status
    assert_not @connection.empty_source
  end

  # Found by running the walk against a fake Nightscout that fails one request
  # in six: a walk that stops inside its first window has finished none, so
  # there is no stretch to carry on from, and its resume found "nothing to
  # resume", did nothing and queued no more. The walk is waiting from the
  # moment it starts.
  test "a walk that stops inside its very first window can still be resumed" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 0 ])
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes)

    walk.run

    assert walk.resuming?
    assert_equal 0, GlucoseReading.count
    span = Nightscout::Backfill::Span.for(@connection)
    assert span, "the place is saved from the start, with nothing in it yet"
    assert_equal ANCHOR, span.newer
    assert_equal ANCHOR, span.older

    serve_history(url: URL, anchor: ANCHOR)
    assert Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_equal 10, GlucoseReading.count
    assert_equal 10, windows_asked.size, "the ten windows, from today, as for any walk"
    assert_equal ANCHOR, windows_asked.first.last
    assert_nil Nightscout::Backfill::Span.for(@connection)
  end

  # Three empty windows in a row, after some data, is the walk's way of telling
  # that the history has ended. The short window that fetches what arrived since
  # the walk began is empty as often as not, and says nothing about the history.
  test "a window that bridges to the place the walk had got to does not count towards the three" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run

    travel_to NOW + 5.minutes
    serve_history(url: URL, anchor: ANCHOR, empty: [ 0, 4, 5 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_equal 8, GlucoseReading.count, "windows 0 to 3, and 6 to 9 past a gap of two"
    assert_equal 70, Nightscout::Backfill.progress[:days]
  end

  test "a source with nothing at all is still empty after a resume" do
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    calls = 0
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return do
      calls += 1
      calls <= 3 ? { status: 500 } : { body: "[]", headers: json }
    end
    Nightscout::Backfill.new(@connection, capabilities: standard, resume_in: 5.minutes).run

    # No window finished, so the place has nothing in it: carrying on from it
    # finds nothing in the diary either, and the source is still empty.
    span = Nightscout::Backfill::Span.for(@connection)
    assert_equal span.newer, span.older
    Nightscout::Backfill.new(@connection, capabilities: standard).run

    assert @connection.reload.empty_source
  end

  # The walk is anchored to when it started, and the instance goes on receiving
  # readings after that. The live sync only reaches back a couple of days, so a
  # resume that jumped straight to the saved place would leave a hole between
  # the two.
  test "a resume a few days later also fetches what arrived since the walk began" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run
    saved = Nightscout::Backfill::Span.for(@connection)

    travel_to NOW + 3.days
    later = Time.current + 1.day
    serve_history(url: URL, anchor: later)
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_windows_cover windows_asked, saved.newer, later
    assert_equal later, windows_asked.first.last, "from today first"
    assert windows_asked.none? { |from, to| from > saved.older + 1.minute && to <= saved.newer },
           "the stretch already imported is not fetched again"
    assert_operator windows_asked.map(&:last).min, :<=, saved.older, "and it went on past the place it had got to"
    assert_equal 70, Nightscout::Backfill.progress[:days]
    assert_nil Nightscout::Backfill::Span.for(@connection)
  end

  test "a place saved more than seven days ago is not trusted: the walk starts from today" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run
    assert Nightscout::Backfill::Span.for(@connection)

    travel_to NOW + 8.days
    anchor = Time.current + 1.day
    serve_history(url: URL, anchor: anchor)

    assert_nil Nightscout::Backfill::Span.for(@connection)
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_equal 10, windows_asked.size, "every window, from today"
    assert_equal anchor, windows_asked.first.last
  end

  test "a place saved six days ago still is" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run

    travel_to NOW + 6.days

    assert Nightscout::Backfill::Span.for(@connection)
  end

  test "a place that cannot be read is treated as no place at all" do
    @connection.update_columns(backfill_span: { "newer" => "yesterday", "older" => nil })

    assert_nil Nightscout::Backfill::Span.for(@connection)
  end

  test "a wrong secret stops the walk at once and never resumes by itself" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ], failure: { status: 401 })
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes)

    walk.run

    assert_not walk.resuming?
    assert_equal 1, windows_asked.count { |_, to| to == ANCHOR - 28.days }, "asked once"
    assert_empty retry_pauses_taken
    assert_equal "failed", Nightscout::Backfill.progress[:state]
    assert_equal "unauthorized", @connection.reload.status
    assert Nightscout::Backfill::Span.for(@connection), "but a restart still carries on from the place it got to"
  end

  test "a path the instance does not serve stops the walk at once and never resumes by itself" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ], failure: { status: 404 })
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes)

    walk.run

    assert_not walk.resuming?
    assert_equal 1, windows_asked.count { |_, to| to == ANCHOR - 28.days }
    assert_empty retry_pauses_taken
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  test "a crash is not a reason to resume by itself either: the job's own retry owns it" do
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_raise(RuntimeError.new("boom"))
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, resume_in: 5.minutes)

    assert_raises(RuntimeError) { walk.run }

    assert_not walk.resuming?
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  # A different Nightscout has its own history.
  test "changing the address or the secret forgets the place" do
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run
    assert Nightscout::Backfill::Span.for(@connection)

    @connection.update!(status: "unreachable", last_error: "nope")
    assert Nightscout::Backfill::Span.for(@connection), "nothing else clears it"

    @connection.update!(api_secret: "another secret")
    assert_nil @connection.reload.backfill_span

    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run
    assert Nightscout::Backfill::Span.for(@connection)

    @connection.update!(url: "https://another.example.com")
    assert_nil @connection.reload.backfill_span
  end

  test "a walk the account erase interrupts leaves no place behind and nothing waiting" do
    serve_history(url: URL, anchor: ANCHOR)
    on_the_wire = 0
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return do
      on_the_wire += 1
      Account.erase! if on_the_wire == 3
      { body: "[]", headers: json }
    end
    walk = Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes)

    assert_equal false, walk.run

    assert_not walk.resuming?
    assert_nil Nightscout::Backfill.progress
    assert_equal 0, NightscoutConnection.count
  end

  test "the walk keeps the Default-mode connection while it waits, and the place with it" do
    @connection.update!(forget_after_import: true)
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ])
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70, resume_in: 5.minutes).run

    assert NightscoutConnection.exists?, "the row is what the person edits to try again"
    assert Nightscout::Backfill::Span.for(@connection)

    serve_history(url: URL, anchor: ANCHOR)
    Nightscout::Backfill.new(@connection, capabilities: standard, target_days: 70).run

    assert_nil NightscoutConnection.first, "and it is forgotten when the walk is finished"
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
