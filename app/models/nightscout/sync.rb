module Nightscout
  # The every-twelve-hours incremental sync (PLAN §5.5). Overlaps the previous
  # run by six hours to catch late uploads; upserts make that free.
  class Sync
    OVERLAP = 6.hours
    FIRST_RUN_REACH = 2.days

    def initialize(connection, client: nil, user: User.sole_user, capabilities: nil)
      @connection = connection
      @user = user
      @importer = Importer.new(connection, client: client, user: user, capabilities: capabilities)
    end

    def run
      from = (@connection.last_synced_at || FIRST_RUN_REACH.ago) - OVERLAP
      to = Time.current + 1.hour

      @importer.import_entries(from: from, to: to)
      @importer.import_treatments(from: from, to: to)
      @importer.import_basal_profiles
      @importer.recompute_touched_days

      @connection.update!(status: "ok", auth_kind: @importer.auth_kind,
                          last_synced_at: Time.current, last_error: nil)
      true
    rescue Unauthorized => e
      record_failure("unauthorized", e)
    rescue Error => e
      record_failure("unreachable", e)
    end

    private

    # A failed sync never reaches the user as an error page: the profile page
    # shows the status dot and the diary keeps serving what it already has.
    def record_failure(status, error)
      @connection.update!(status: status, last_error: error.message)
      Rails.logger.warn("Nightscout sync failed: #{error.message}")
      false
    end
  end
end
