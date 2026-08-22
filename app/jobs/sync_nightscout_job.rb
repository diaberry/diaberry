class SyncNightscoutJob < ApplicationJob
  queue_as :default

  # Serialized with BackfillJob through the shared group: the two must never
  # import at the same time. A sync enqueued during a backfill waits its turn
  # and then runs — harmless, since imports are idempotent upserts.
  limits_concurrency to: 1, key: "nightscout", group: "nightscout", duration: 6.hours

  def perform
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    # A backfill is already walking the whole history; syncing on top of it
    # would just duplicate the requests.
    return if Nightscout::Backfill.running?

    Nightscout::Sync.new(connection).run
  end
end
