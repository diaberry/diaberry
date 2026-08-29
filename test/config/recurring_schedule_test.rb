require "test_helper"

# The sync interval is written down in five places — the schedule itself, the
# two job semaphores, the sentence on the Profile screen, and the prose in
# SPEC and README. The first four can be held together here, the way the token
# bundle is (AGENTS.md); prose is left to review.
class RecurringScheduleTest < ActiveSupport::TestCase
  INTERVAL = 6

  def schedule
    YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
        .fetch("production").fetch("nightscout_sync")
  end

  test "the Nightscout sync is scheduled every six hours" do
    assert_equal "SyncNightscoutJob", schedule["class"]
    assert_equal "every #{INTERVAL} hours", schedule["schedule"]
  end

  # A sentence that drifts from the schedule is worse than no sentence: it is
  # the only place the owner is ever told how often this happens.
  test "the Profile screen names the interval the schedule actually runs at" do
    sentence = Rails.root.join("app/views/profile/_source_manage.html.erb").read

    assert_includes sentence, "checks Nightscout every #{INTERVAL} hours"
  end

  # A semaphore left behind by a killed process expires on its own. If that
  # took as long as the interval, one killed run would cost the next scheduled
  # sync its whole slot (SPEC §10).
  test "the Nightscout semaphores expire well inside one interval" do
    [ SyncNightscoutJob, BackfillJob ].each do |job|
      duration = job.concurrency_duration

      assert_operator duration, :<, INTERVAL.hours,
                      "#{job}'s semaphore outlasts the gap between syncs"
    end
  end
end
