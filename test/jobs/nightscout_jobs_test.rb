require "test_helper"

class NightscoutJobsTest < ActiveJob::TestCase
  URL = "https://mia-cgm.example.com".freeze

  # Same reason as Nightscout::BackfillTest: the backfill windows off
  # `Time.current`, the fixtures carry an absolute date, and an unpinned clock
  # slides the one off the other until the imported document falls outside
  # every window and the count quietly reads zero.
  NOW = Time.utc(2026, 8, 19, 9).freeze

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
end
