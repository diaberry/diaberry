class BackfillJob < ApplicationJob
  queue_as :backfill

  # One Nightscout conversation at a time — shared with SyncNightscoutJob via
  # the group, so a sync and a backfill can never import concurrently. When the
  # duration expires, Solid Queue assumes the holder died and lets the next job
  # in — so it must outlast a real backfill (minutes, even paging years) and
  # expire well inside the interval between syncs, which is the same two hours
  # the sync job holds.
  limits_concurrency to: 1, key: "nightscout", group: "nightscout", duration: 2.hours

  def perform(target_days: Nightscout::Backfill::TARGET_DAYS)
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    Nightscout::Backfill.new(connection, target_days: target_days).run
  end
end
