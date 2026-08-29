class SyncNightscoutJob < ApplicationJob
  queue_as :default

  # Serialized with BackfillJob through the shared group: the two must never
  # import at the same time. A sync enqueued during a backfill waits its turn
  # and then runs — harmless, since imports are idempotent upserts.
  #
  # The duration is what a semaphore left behind by a killed process costs, so
  # it has to expire well inside the six hours between runs: at the interval
  # itself, one killed run would block the next scheduled sync for its whole
  # slot. A sync is minutes at worst.
  limits_concurrency to: 1, key: "nightscout", group: "nightscout", duration: 2.hours

  def perform
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    # The overlap after a switch to Default is over: the row was kept only so
    # nothing fell between the two sources during the handover (SPEC §5.9). It
    # goes without another fetch - there is nothing left to fetch it for.
    return connection.destroy if past_deadline?(connection)

    # A backfill is already walking the whole history; syncing on top of it
    # would just duplicate the requests.
    return if Nightscout::Backfill.running?

    Nightscout::Sync.new(connection).run

    # The deadline can pass while the run is in flight, and the point of the
    # overlap is that the last sync before it ends actually happens.
    connection.destroy if past_deadline?(connection)
  end

  private

  def past_deadline?(connection)
    connection.read_until.present? && !connection.reading?
  end
end
