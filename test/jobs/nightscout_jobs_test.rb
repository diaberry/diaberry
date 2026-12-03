require "test_helper"
require_relative "../support/nightscout_history"

class NightscoutJobsTest < ActiveJob::TestCase
  include NightscoutHistory

  URL = "https://mia-cgm.example.com".freeze

  # Same reason as Nightscout::BackfillTest: the backfill windows off
  # `Time.current`, the fixtures carry an absolute date, and an unpinned clock
  # slides the one off the other until the imported document falls outside
  # every window and the count quietly reads zero.
  NOW = Time.utc(2026, 8, 19, 9).freeze

  # Where the first window of a walk begun at NOW ends (a day past the present).
  ANCHOR = (NOW + 1.day).freeze

  setup do
    travel_to NOW
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Nightscout::Backfill.clear_progress
    Nightscout::Chase.clear!
  end

  test "the backfill job does nothing without a connection" do
    assert_nothing_raised { BackfillJob.perform_now }
  end

  # The schedule outlives an erase (`config/recurring.yml`), so the next tick of
  # every job arrives at a diary with no account in it, and none of them may
  # find something to do there or ask Nightscout for it (SPEC §6.5).
  test "every scheduled job that arrives after an erase does nothing" do
    @user.create_nightscout_connection!(url: URL, api_secret: "secret", status: "ok")
    Account.erase!

    assert_no_enqueued_jobs do
      SyncNightscoutJob.perform_now("fast")
      SyncNightscoutJob.perform_now("deep")
      SyncNightscoutJob.perform_now("chase")
      BackfillJob.perform_now
      BackfillJob.perform_now(target_days: 70, resume: 2)
      RecomputeDayStatsJob.perform_now
      RefileDaysJob.perform_now("2026-08-01T00:00:00Z", "2026-08-02T00:00:00Z")
      ExperimentVerdictJob.perform_now
      CleanupJob.perform_now
    end

    Rails.application.eager_load!
    assert_equal 0, ApplicationRecord.descendants.reject(&:abstract_class?).sum(&:count)
    assert_nil Nightscout::Backfill.progress
  end

  test "the backfill job imports through the connection" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok")
    stub_all(entries: [ { "_id" => "a", "date" => (Time.utc(2026, 8, 18, 12).to_f * 1000).round, "sgv" => 120 } ])

    BackfillJob.perform_now

    assert_equal 1, GlucoseReading.count
  end

  test "the backfill job passes target_days through" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok")
    stub_all(entries: [])

    BackfillJob.perform_now(target_days: 28)

    assert_equal 28, Nightscout::Backfill.progress[:target]
  end

  test "the sync job stands aside while a backfill is running" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok")
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY, { state: "running", days: 14 })
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_not_requested :get, %r{#{URL}/api/v1/entries}
  end

  test "the sync job runs when no backfill is in flight" do
    connection = @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                                     last_synced_at: 1.day.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
    assert_equal "ok", connection.reload.status
  end

  # The overlap is over: the row was kept only so nothing fell between the two
  # sources during the handover, and now it goes.
  test "the sync destroys a connection past read_until without fetching" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                        read_until: 1.minute.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_nil NightscoutConnection.first
    assert_not_requested :get, %r{#{URL}/api/v1/entries}
  end

  test "the sync destroys a connection whose deadline passes during the run" do
    connection = @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                                     last_synced_at: 1.day.ago,
                                                     read_until: 1.second.from_now)
    stub_all(entries: [])

    travel 2.seconds do
      SyncNightscoutJob.perform_now
    end

    assert_nil NightscoutConnection.find_by(id: connection.id)
  end

  # ---- the two depths and the backoff (SPEC §5.5) ----

  test "the poll runs fast, and the sweep runs deep" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                        last_synced_at: 1.hour.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now
    assert_not_requested :get, %r{#{URL}/api/v1/profile.json}

    SyncNightscoutJob.perform_now("deep")
    assert_requested :get, %r{#{URL}/api/v1/profile.json}
  end

  # A Nightscout that has gone away is otherwise asked 288 times a day for
  # nothing. Three refusals is enough to be sure, and half an hour is short
  # enough that nobody notices the difference once it comes back.
  test "three failed checks in a row stand the poll down for half an hour" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "unreachable",
                                        last_synced_at: 1.day.ago,
                                        consecutive_failures: 3, last_checked_at: 1.minute.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_not_requested :get, %r{#{URL}/api/v1/entries}
  end

  test "the poll tries again once the half hour is up" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "unreachable",
                                        last_synced_at: 1.day.ago,
                                        consecutive_failures: 3, last_checked_at: 31.minutes.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
  end

  test "two failures are not three, and the poll keeps polling" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "unreachable",
                                        last_synced_at: 1.day.ago,
                                        consecutive_failures: 2, last_checked_at: 1.minute.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
  end

  # The sweep is four requests a day whatever the instance is doing. Standing
  # it down as well would mean an instance that came back overnight waited for
  # a poll that had already given up on it.
  test "the deep sweep ignores the backoff" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "unreachable",
                                        last_synced_at: 1.day.ago,
                                        consecutive_failures: 9, last_checked_at: 1.minute.ago)
    stub_all(entries: [])

    SyncNightscoutJob.perform_now("deep")

    assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
  end

  test "a successful check snaps the poll back to five minutes" do
    connection = @user.create_nightscout_connection!(
      url: URL, api_secret: "s", status: "unreachable", last_synced_at: 1.day.ago,
      consecutive_failures: 3, last_checked_at: 31.minutes.ago
    )
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_equal 0, connection.reload.consecutive_failures
    assert_equal "ok", connection.status
  end

  # ---- the chase (SPEC §5.5) ----
  #
  # Two five-minute cycles hold a constant phase, so a poll that is unlucky by
  # forty seconds fetches every reading nearly five minutes old, forever. A run
  # that lands a reading books one more look for when the next one is due.

  test "a poll that lands a reading books a chase for when the next one is due" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                        last_synced_at: 1.hour.ago)
    at = NOW - 30.seconds
    stub_all(entries: [ { "_id" => "n1", "date" => (at.to_f * 1000).round, "sgv" => 120 } ])

    assert_enqueued_with(job: SyncNightscoutJob, args: [ "chase" ],
                         at: at + Nightscout::Sync::EVERY + Nightscout::Chase::SLACK) do
      SyncNightscoutJob.perform_now
    end
  end

  test "a chase is a fast run, and clears its own booking" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                        last_synced_at: 1.hour.ago)
    at = NOW - 30.seconds
    stub_all(entries: [ { "_id" => "n1", "date" => (at.to_f * 1000).round, "sgv" => 120 } ])
    SyncNightscoutJob.perform_now
    assert_not_nil Nightscout::Chase.due_at

    travel_to Nightscout::Chase.due_at do
      SyncNightscoutJob.perform_now("chase")
    end

    assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 2
    assert_not_requested :get, %r{#{URL}/api/v1/profile.json}
    # Nothing new landed, so this one booked a retry a minute on rather than
    # leaving the booking it arrived on in place.
    assert_equal NOW - 30.seconds + Nightscout::Sync::EVERY + Nightscout::Chase::SLACK +
                 Nightscout::Chase::RETRY_AFTER, Nightscout::Chase.due_at
  end

  test "a poll that finds nothing while a chase is pending books nothing more" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                        last_synced_at: 1.hour.ago)
    at = NOW - 30.seconds
    stub_all(entries: [ { "_id" => "n1", "date" => (at.to_f * 1000).round, "sgv" => 120 } ])
    SyncNightscoutJob.perform_now

    assert_no_enqueued_jobs(only: SyncNightscoutJob) do
      travel 2.minutes do
        SyncNightscoutJob.perform_now
      end
    end
  end

  # An instance that is not answering is the backoff's problem, not the chase's.
  test "a failed check books no chase" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok",
                                        last_synced_at: 1.hour.ago)
    stub_all(entries: [])
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(status: 500, body: "")

    assert_no_enqueued_jobs(only: SyncNightscoutJob) do
      SyncNightscoutJob.perform_now
    end
  end

  test "the recompute job brings stale aggregates in line with the current range" do
    day = Date.new(2026, 8, 18)
    GlucoseReading.import([
      { measured_at: day.in_time_zone("UTC").beginning_of_day + 8.hours, value_mgdl: 80,
        source_uid: "x", day: day }
    ])
    DayStat.recompute(day, user: @user)
    assert_in_delta 100.0, DayStat.find_by!(day: day).pct_target, 0.001

    @user.update!(low_mgdl: 100.0, high_mgdl: 200.0)
    RecomputeDayStatsJob.perform_now

    stat = DayStat.find_by!(day: day)
    assert_in_delta 100.0, stat.pct_low, 0.001
    assert_in_delta 100.0, stat.range_low_mgdl, 0.001
    assert_empty DayStat.stale_for(100.0, 200.0)
  end

  # ---- the history walk resumes by itself, a little at a time (SPEC §5.4) ----

  test "a walk that could not reach Nightscout queues itself again, in five minutes" do
    walk_that_stops_at_the_fifth_window

    BackfillJob.perform_now(target_days: 70)

    assert_equal 4, GlucoseReading.count
    assert_equal [ [ 5.minutes, 1 ] ], queued_resumes
    assert_equal "waiting", Nightscout::Backfill.progress[:state]
    assert_equal 70, queued_resume_arguments.first[:target_days], "it carries what it was asked for"
  end

  test "the resume carries on from where it stopped and asks for none of what is in" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    serve_history(url: URL, anchor: ANCHOR)

    assert_no_enqueued_jobs(only: BackfillJob) do
      travel 5.minutes do
        BackfillJob.perform_now(target_days: 70, resume: 1)
      end
    end

    # The walk went on for five minutes after it began, and what came in since
    # is a window of five minutes, not of a week. Then windows 4 to 9.
    bridge, *older = windows_asked
    assert_equal [ ANCHOR - 1.minute, ANCHOR + 5.minutes ], bridge
    assert_equal 6, older.size, "windows 4 to 9, and no more"
    assert older.all? { |_, to| to <= ANCHOR - 28.days + 1.minute }
    assert_equal 11, GlucoseReading.count, "the ten windows, and the one reading the bridge window found"
    assert_equal "done", Nightscout::Backfill.progress[:state]
    assert_not @connection.reload.empty_source
  end

  # It keeps at it for three days, because the people it is for will not know
  # there is anything to press: five minutes, fifteen, forty-five, two hours,
  # six, and then twelve hours at a time, as long as the try falls inside the
  # three days. Then it says so.
  test "it goes on trying for about three days, waiting longer as it goes, and then says it failed" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    assert_equal "waiting", Nightscout::Backfill.progress[:state]

    waited = let_every_resume_come_due

    assert_equal [ 5.minutes, 15.minutes, 45.minutes, 2.hours, 6.hours ] + [ 12.hours ] * 5, waited
    assert_operator Time.current, :<=, NOW + 3.days, "the last try is inside the three days"
    assert_operator Time.current, :>, NOW + 2.days, "and it is a long way into them"
    assert_empty queued_resumes, "the last failure queues nothing"
    assert_equal "failed", Nightscout::Backfill.progress[:state]
    assert_equal "unreachable", @connection.reload.status
    assert_empty GlucoseReading.where("measured_at < ?", ANCHOR - 28.days), "nothing past the stop was imported"
  end

  test "it stays waiting, on every screen, through the twelve-hour pauses" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)

    waited = let_every_resume_come_due do
      next unless queued_resumes.last&.first == 12.hours

      travel 11.hours do
        assert Nightscout::Backfill.waiting?, "a pause of twelve hours outlasts an ordinary progress line"
      end
    end

    assert_equal 12.hours, waited.last
  end

  test "a try that would fall after the three days is not queued" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    enqueued_jobs.clear

    BackfillJob.perform_now(target_days: 70, resume: 7, give_up_at: NOW + 6.hours)

    assert_empty queued_resumes
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  test "after the last resume a restart by hand carries on from the saved place too" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    let_every_resume_come_due
    assert_equal "failed", Nightscout::Backfill.progress[:state]
    enqueued_jobs.clear

    serve_history(url: URL, anchor: ANCHOR)
    BackfillJob.perform_now(target_days: 70)

    assert_equal "done", Nightscout::Backfill.progress[:state]
    assert windows_asked.any? && windows_asked.all? { |_, to| to <= ANCHOR - 28.days + 1.minute },
           "only windows past the stop: none of the first four again, and nothing to bridge, the last try having done it"
    assert_empty queued_resumes
  end

  test "a restart by hand after three days of trying is given three days of its own" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    let_every_resume_come_due
    enqueued_jobs.clear

    BackfillJob.perform_now(target_days: 70)

    assert_equal [ [ 5.minutes, 1 ] ], queued_resumes
  end

  test "a walk that stops inside its very first window is resumed too" do
    walk_that_stops_at_the_fifth_window
    serve_history(url: URL, anchor: ANCHOR, down: [ 0 ])

    BackfillJob.perform_now(target_days: 70)

    assert_equal [ [ 5.minutes, 1 ] ], queued_resumes
    assert_equal "waiting", Nightscout::Backfill.progress[:state]

    enqueued_jobs.clear
    serve_history(url: URL, anchor: ANCHOR)
    BackfillJob.perform_now(target_days: 70, resume: 1)

    assert_equal "done", Nightscout::Backfill.progress[:state]
    assert_equal 10, GlucoseReading.count
    assert_empty queued_resumes
  end

  test "a wrong secret queues nothing" do
    walk_that_stops_at_the_fifth_window(failure: { status: 401 })

    BackfillJob.perform_now(target_days: 70)

    assert_empty queued_resumes
    assert_equal "failed", Nightscout::Backfill.progress[:state]
  end

  test "a path that is not there queues nothing" do
    walk_that_stops_at_the_fifth_window(failure: { status: 404 })

    BackfillJob.perform_now(target_days: 70)

    assert_empty queued_resumes
  end

  # A walk can finish, or be started over from the address, between the
  # moment a resume is queued and the moment it comes due.
  test "a resume with nothing to resume does nothing" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok")
    stub_all(entries: [])

    BackfillJob.perform_now(target_days: 70, resume: 1)

    assert_not_requested :get, %r{#{URL}/api/v1/entries}
    assert_nil Nightscout::Backfill.progress
    assert_empty queued_resumes
  end

  test "a resume that was queued before the connection was changed does nothing" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    @connection.update!(url: "https://another.example.com")
    serve_history(url: "https://another.example.com", anchor: ANCHOR)

    BackfillJob.perform_now(target_days: 70, resume: 1)

    assert_empty windows_asked
  end

  # Someone pressed "Try now" while a resume was queued. That press started a
  # walk of its own, and the queued one is now a second chain: left alone it
  # would run a try of its own whenever it came due, and every press would add
  # one more.
  test "a try that was queued before someone pressed Try now does nothing when it comes due" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    queued_before = queued_resume_arguments.last
    enqueued_jobs.clear

    travel 1.minute
    Nightscout::Backfill.begin_again
    BackfillJob.perform_now(target_days: 70)
    assert_equal [ [ 5.minutes, 1 ] ], queued_resumes, "the press started a chain of its own"
    enqueued_jobs.clear

    serve_history(url: URL, anchor: ANCHOR)
    travel 4.minutes
    BackfillJob.perform_now(**queued_before)

    assert_empty windows_asked, "the old try asked for nothing"
    assert_equal "waiting", Nightscout::Backfill.progress[:state], "and the new chain's line stands"
    assert_empty queued_resumes, "and queued nothing"
  end

  test "a try that comes due while a walk is under way leaves it to that walk" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    queued_before = queued_resume_arguments.last
    enqueued_jobs.clear
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 28, target: 70, updated_at: Time.current })
    serve_history(url: URL, anchor: ANCHOR)

    travel 5.minutes
    BackfillJob.perform_now(**queued_before)

    assert_empty windows_asked
    assert_equal "running", Nightscout::Backfill.progress[:state]
    assert_empty queued_resumes
  end

  # What arrives live is worth having the moment the instance is back, and the
  # two share a lock, so they take turns rather than overlap.
  test "the sync is not held off while a resume is waiting" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok", last_synced_at: 1.hour.ago)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "waiting", days: 28, target: 70, resume_at: NOW + 5.minutes })
    stub_all(entries: [])

    SyncNightscoutJob.perform_now

    assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
  end

  # ---- a walk whose process was killed is found, and finished (SPEC §5.4) ----
  #
  # Found while measuring the one-process layout: after a kill in the middle of
  # a walk, its line said "running" for six hours. The sync stood aside for it,
  # so no new reading arrived, and the history buttons did nothing. The sync is
  # the check that was standing aside, so it is the one that notices.

  test "the sync takes down the line of a walk that was killed, and queues the rest of it" do
    walk_that_stops_at_the_fifth_window
    BackfillJob.perform_now(target_days: 70)
    enqueued_jobs.clear
    killed_while_running(target: 70)
    serve_history(url: URL, anchor: ANCHOR)

    travel 20.minutes do
      SyncNightscoutJob.perform_now

      assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
      assert_equal [ 70 ], queued_resume_arguments.map { it[:target_days] }
      assert_equal [ 1 ], queued_resume_arguments.map { it[:resume] }, "it is the rest of a walk, not a new one"
      assert_nil Nightscout::Backfill.progress, "the line that said running is down"

      arguments = queued_resume_arguments.last
      enqueued_jobs.clear
      serve_history(url: URL, anchor: ANCHOR)
      BackfillJob.perform_now(**arguments)
    end

    # It went on from the place the killed walk had saved: what came in since
    # (a window of the twenty minutes, not of a week), then windows 4 to 9, and
    # none of the four that were in.
    bridge, *older = windows_asked
    assert_equal [ ANCHOR - 1.minute, ANCHOR + 20.minutes ], bridge
    assert_equal 6, older.size, "windows 4 to 9, and no more"
    assert older.all? { |_, to| to <= ANCHOR - 28.days + 1.minute }
    assert_equal "done", Nightscout::Backfill.progress[:state]
  end

  test "a walk that was killed before it saved a place is taken down and not started again from today" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok", last_synced_at: 1.hour.ago)
    killed_while_running(target: 70)
    stub_all(entries: [])

    travel 20.minutes do
      SyncNightscoutJob.perform_now

      assert_requested :get, %r{#{URL}/api/v1/entries}, at_least_times: 1
      assert_equal [ 1 ], queued_resume_arguments.map { it[:resume] }
      assert_nil Nightscout::Backfill.progress, "the line that said running is down"

      # What the queued job finds is no place to carry on from, and a walk from
      # today would be a second one: it ends there, saying nothing.
      arguments = queued_resume_arguments.last
      enqueued_jobs.clear
      assert_no_enqueued_jobs only: BackfillJob do
        BackfillJob.perform_now(**arguments)
      end
      assert_nil Nightscout::Backfill.progress
    end
  end

  test "the sync still stands aside for a walk that is going, however slow the instance" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok")
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 14, target: 70, updated_at: NOW - 10.minutes })
    stub_all(entries: [])

    assert_no_enqueued_jobs only: BackfillJob do
      SyncNightscoutJob.perform_now
    end

    assert_not_requested :get, %r{#{URL}/api/v1/entries}
    assert_equal "running", Nightscout::Backfill.progress[:state]
  end

  test "a sync with no walk anywhere queues none" do
    @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok", last_synced_at: 1.hour.ago)
    stub_all(entries: [])

    assert_no_enqueued_jobs only: BackfillJob do
      SyncNightscoutJob.perform_now
    end
  end

  private

  # These jobs build their own client, so the capability probe runs for real.
  # The stubs answer any query, which is what a filter-ignoring instance does.
  def stub_all(entries:)
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{#{URL}/api/v1/status.json}).to_return(body: "{}", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/profile.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/treatments.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/devicestatus.json}).to_return(body: "[]", headers: json)
    stub_request(:get, %r{#{URL}/api/v1/entries}).to_return(body: entries.to_json, headers: json)
  end

  # A seventy-day walk (ten windows) against an instance that will not answer
  # for the fifth. The capabilities are known, as they are after the connect
  # probe, so the walk goes straight to the windows.
  def walk_that_stops_at_the_fifth_window(failure: { status: 500 })
    @connection = @user.create_nightscout_connection!(url: URL, api_secret: "s", status: "ok")
    @connection.update_column(:capabilities, Nightscout::Capabilities.assuming.to_h)
    stub_all(entries: [])
    serve_history(url: URL, anchor: ANCHOR, down: [ 4 ], failure: failure)
  end

  # What the job left in the queue for a later try: [how long from now, which
  # try it will be].
  def queued_resumes
    queued_resume_arguments.zip(enqueued_jobs.select { it[:job] == BackfillJob }).map do |arguments, job|
      [ (Time.at(job[:at]) - Time.current).round.seconds, arguments[:resume] ]
    end
  end

  # Lets each resume the job queued for itself come due in turn, with the clock
  # moved on by the wait, until it queues none. What is waited, in order. A
  # block is given each wait before the time passes.
  def let_every_resume_come_due
    waited = []
    while (wait, = queued_resumes.last)
      yield if block_given?
      arguments = queued_resume_arguments.last
      waited << wait
      enqueued_jobs.clear
      travel wait
      BackfillJob.perform_now(**arguments)
    end
    waited
  end

  def queued_resume_arguments
    enqueued_jobs.select { it[:job] == BackfillJob }.map { ActiveJob::Arguments.deserialize(it[:args]).first }
  end

  # What a kill leaves behind: the line of a walk that said "running" with the
  # last window it finished, and nobody to say it stopped. It was last touched
  # at NOW; the tests then let the clock move on.
  def killed_while_running(target:)
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 28, target: target, updated_at: NOW })
  end
end
