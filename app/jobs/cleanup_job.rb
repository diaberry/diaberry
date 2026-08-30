class CleanupJob < ApplicationJob
  queue_as :low

  KEEP_FINISHED_FOR = 2.days
  KEEP_FAILED_FOR = 30.days

  # An expired reveal link is still what a share row reads to say "ran out 20
  # Aug", so it outlives its own expiry by a month rather than going with it.
  KEEP_SPENT_LINKS_FOR = 30.days

  def perform
    prune_finished_jobs
    prune_failed_jobs
    # A device row past its thirty days is refused on sight and deleted by the
    # request that presents it — but a device nobody opens again would sit in
    # "Devices signed in" for ever, claiming to be signed in when it is not
    # (SPEC §6.1).
    Device.expired.delete_all
    ActiveStorage::Blob.unattached.where(created_at: ..1.day.ago).find_each(&:purge_later)

    forget_expired_setup_secrets
    prune_spent_links
    Beacon::PendingCredential.discard_if_abandoned!
    # Belt and braces: the ring buffer prunes itself on every write, so this
    # only matters on an instance nothing has uploaded to for a while
    # (SPEC §3.14).
    Beacon::RingBuffer.prune
  end

  private

  # The upload password is stored nowhere else, so a `/s/` link carries it for
  # its seven-day life (SPEC §3.16). Once the link is spent the password has no
  # business still being on the row. `update_all` would write past the
  # encryption, so each row is saved properly.
  def forget_expired_setup_secrets
    RevealLink.where(kind: "upload_setup")
              .where.not(secret: nil)
              .where(expires_at: ...Time.current)
              .find_each { it.update!(secret: nil) }
  end

  def prune_spent_links
    RevealLink.where(expires_at: ...KEEP_SPENT_LINKS_FOR.ago).delete_all
  end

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
