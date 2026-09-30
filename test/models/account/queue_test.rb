require "test_helper"

# What the job queue holds when the account is erased (SPEC §6.5). Queued jobs
# carry their arguments, and one that fires after the erase must find nothing to
# do. What is running now, and the schedule, are not the erase's to remove.
#
# Production keeps the queue in its own database and development and test have
# none, so the real queue schema is loaded into the test database for the
# length of one test. SQLite rolls DDL back with the transaction the test runs
# in, and what Active Record cached about those tables is dropped again after.
class Account::QueueTest < ActiveSupport::TestCase
  setup do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :solid_queue
    with_user
  end

  teardown do
    ActiveJob::Base.queue_adapter = @adapter
    SolidQueue::Record.descendants.each(&:reset_column_information)
  end

  def enqueue(job_class, *arguments, wait: nil)
    job = wait ? job_class.set(wait: wait).perform_later(*arguments) : job_class.perform_later(*arguments)
    SolidQueue::Job.find_by!(active_job_id: job.job_id)
  end

  # Takes a job that was just enqueued out of the ready state, into another.
  def unready(job) = job.ready_execution.destroy!.then { job }

  test "what has not started, what failed and what finished all go; what is running does not" do
    enqueue(RecomputeDayStatsJob)
    enqueue(RefileDaysJob, "2026-08-01T00:00:00Z", "2026-08-02T00:00:00Z", wait: 1.hour)
    enqueue(BackfillJob)
    enqueue(BackfillJob)
    SolidQueue::FailedExecution.create!(job: unready(enqueue(CleanupJob)), exception: RuntimeError.new("boom"))
    unready(enqueue(CleanupJob)).update!(finished_at: 1.minute.ago)
    running = unready(enqueue(CleanupJob))
    worker = SolidQueue::Process.create!(kind: "Worker", name: "worker-1", pid: 1, last_heartbeat_at: Time.current)
    SolidQueue::ClaimedExecution.create!(job_id: running.id, process: worker)
    SolidQueue::RecurringTask.create!(key: "nightscout_sync", class_name: "SyncNightscoutJob",
                                      schedule: "every 5 minutes")

    assert_equal [ 1, 1, 1, 1 ], [ SolidQueue::ScheduledExecution, SolidQueue::BlockedExecution,
                                   SolidQueue::FailedExecution, SolidQueue::ClaimedExecution ].map(&:count),
                 "the queue was not set up the way this test means it to be"
    assert_operator SolidQueue::ReadyExecution.count, :>=, 2

    Account.erase!

    assert_equal [ 0, 0, 0, 0 ], [ SolidQueue::ReadyExecution, SolidQueue::ScheduledExecution,
                                   SolidQueue::BlockedExecution, SolidQueue::FailedExecution ].map(&:count)
    assert_equal [ running.id ], SolidQueue::Job.pluck(:id), "only the job that is running is left"
    assert_equal 1, SolidQueue::ClaimedExecution.count
    assert_equal 1, SolidQueue::Process.count, "the supervisor's rows are not the erase's"
    assert_equal 1, SolidQueue::RecurringTask.count, "the schedule has to outlive an erase"
  end

  # Development and test run no queue, and an erase there must not go looking
  # for one.
  test "another adapter's jobs are not touched" do
    enqueue(RecomputeDayStatsJob)
    ActiveJob::Base.queue_adapter = :test

    Account.erase!

    assert_equal 1, SolidQueue::Job.count
  end
end
