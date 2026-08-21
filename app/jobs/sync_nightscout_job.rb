class SyncNightscoutJob < ApplicationJob
  queue_as :default

  def perform
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    # A backfill is already walking the whole history; syncing on top of it
    # would just duplicate the requests.
    return if Nightscout::Backfill.running?

    Nightscout::Sync.new(connection).run
  end
end
