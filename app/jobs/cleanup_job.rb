class CleanupJob < ApplicationJob
  queue_as :low

  KEEP_FINISHED_FOR = 2.days
  KEEP_FAILED_FOR = 30.days

  def perform
    prune_finished_jobs
    prune_failed_jobs
    # A device row past its thirty days is refused on sight and deleted by the
    # request that presents it — but a device nobody opens again would sit in
    # "Devices signed in" for ever, claiming to be signed in when it is not
    # (SPEC §6.1).
    Device.expired.delete_all
    ActiveStorage::Blob.unattached.where(created_at: ..1.day.ago).find_each(&:purge_later)
  end

  private

  def prune_finished_jobs
    return unless defined?(SolidQueue::Job)
    SolidQueue::Job.clear_finished_in_batches(finished_before: KEEP_FINISHED_FOR.ago)
  rescue StandardError => e
    Rails.logger.warn("Job cleanup skipped: #{e.message}")
  end

  # clear_finished_in_batches only clears jobs with finished_at set — a failed
  # job never gets one, so failed executions (each holding a full backtrace)
  # would otherwise accumulate for the life of the app. Thirty days is long
  # enough to notice and diagnose; deleting the job row cascades to the
  # execution via the queue schema's foreign key.
  def prune_failed_jobs
    return unless defined?(SolidQueue::Job)
    stale = SolidQueue::FailedExecution.where(created_at: ..KEEP_FAILED_FOR.ago).select(:job_id)
    SolidQueue::Job.where(id: stale).in_batches(of: 100).delete_all
  rescue StandardError => e
    Rails.logger.warn("Failed-job cleanup skipped: #{e.message}")
  end
end
