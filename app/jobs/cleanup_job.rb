class CleanupJob < ApplicationJob
  queue_as :low

  KEEP_FINISHED_FOR = 2.days

  def perform
    prune_finished_jobs
    ActiveStorage::Blob.unattached.where(created_at: ..1.day.ago).find_each(&:purge_later)
  end

  private

  def prune_finished_jobs
    return unless defined?(SolidQueue::Job)
    SolidQueue::Job.clear_finished_in_batches(finished_before: KEEP_FINISHED_FOR.ago)
  rescue StandardError => e
    Rails.logger.warn("Job cleanup skipped: #{e.message}")
  end
end
