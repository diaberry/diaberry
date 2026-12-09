require "test_helper"

# The sync cadence is written down in several places — the two schedule
# entries, the two job semaphores, the sentence on the Profile screen, and the
# prose in SPEC, the README and the guide. The first four can be held together here, the way
# the token bundle is (AGENTS.md); prose is left to review.
class RecurringScheduleTest < ActiveSupport::TestCase
  POLL = 5      # minutes between fast polls
  SWEEP = 6     # hours between deep sweeps

  def entry(name)
    YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
        .fetch("production").fetch(name)
  end

  test "the Nightscout poll is scheduled every five minutes" do
    assert_equal "SyncNightscoutJob", entry("nightscout_sync")["class"]
    assert_equal "every #{POLL} minutes", entry("nightscout_sync")["schedule"]
  end

  # The deep sweep is the same job asked for the six-hour overlap, which is
  # what catches an upload that arrived late (SPEC §5.5).
  test "the deep sweep is the same job, six-hourly, asked for a deep run" do
    assert_equal "SyncNightscoutJob", entry("nightscout_sweep")["class"]
    assert_equal "every #{SWEEP} hours", entry("nightscout_sweep")["schedule"]
    assert_equal [ "deep" ], entry("nightscout_sweep")["args"]
  end

  # Between the verdicts (2am) and the cleanup (4am), and on a host with no
  # terminal only: the job returns at once anywhere else (SPEC §13.3).
  test "the nightly backup for a host with no terminal runs at three in the morning" do
    assert_equal "NightlyBackupJob", entry("nightly_backup")["class"]
    assert_equal "every day at 3am", entry("nightly_backup")["schedule"]
  end

  # A sentence that drifts from the schedule is worse than no sentence: it is
  # the only place the owner is ever told how often this happens.
  test "the Profile screen names the interval the schedule actually runs at" do
    sentence = Rails.root.join("app/views/profile/_source_manage.html.erb").read

    assert_includes sentence, "checks Nightscout every #{POLL} minutes"
  end

  # A semaphore left behind by a killed process expires on its own, and until
  # it does it blocks every run. It only has to outlast the slowest real one —
  # a deep sweep or a backfill, both minutes — so it is sized against that
  # rather than against the poll, which it now deliberately outlasts by a few
  # cycles (SPEC §10).
  test "the Nightscout semaphores expire well inside a deep sweep" do
    [ SyncNightscoutJob, BackfillJob ].each do |job|
      duration = job.concurrency_duration

      assert_operator duration, :<, SWEEP.hours,
                      "#{job}'s semaphore outlasts the gap between sweeps"
      assert_operator duration, :<=, 15.minutes,
                      "#{job}'s semaphore costs too many polls when a process is killed"
    end
  end
end
