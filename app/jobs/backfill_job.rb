class BackfillJob < ApplicationJob
  queue_as :backfill

  # One Nightscout conversation at a time — shared with SyncNightscoutJob via
  # the group, so a sync and a backfill can never import concurrently. The
  # duration must outlast the slowest real run (a backfill against a slow
  # instance can take hours): when it expires, Solid Queue assumes the holder
  # died and lets the next job in.
  limits_concurrency to: 1, key: "nightscout", group: "nightscout", duration: 6.hours

  def perform
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    Nightscout::Backfill.new(connection).run
  end
end
