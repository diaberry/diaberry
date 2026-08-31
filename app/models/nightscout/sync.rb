module Nightscout
  # The every-six-hours incremental sync (SPEC §5.5). Overlaps the previous run
  # by six hours to catch late uploads — a phone offline for an evening — and
  # upserts make that free.
  class Sync
    # How often the scheduled sync actually runs. `config/recurring.yml` is what
    # drives the scheduler; this is the same number where Ruby needs it — the
    # loop light's thresholds and the copy that tells a person the cadence. A
    # test fails if the two drift apart.
    EVERY = 6.hours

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
      @importer.import_on_board(from: from, to: to)
      @importer.import_basal_profiles
      @importer.recompute_touched_days

      @connection.update!(status: "ok", auth_kind: @importer.auth_kind,
                          last_synced_at: Time.current, last_error: nil)
      true
    rescue Unauthorized => e
      record_failure("unauthorized", e)
    rescue Error => e
      record_failure("unreachable", e)
    rescue StandardError => e
      record_unexpected("sync", e)
      raise
    end

    private

    # A failed sync never reaches the user as an error page: the profile page
    # shows the status dot and the diary keeps serving what it already has.
    def record_failure(status, error)
      @connection.update!(status: status, last_error: error.message)
      Rails.logger.warn("Nightscout sync failed: #{error.message}")
      false
    end

    # Not a Nightscout answer but a bug or environment failure (a locked
    # database, a killed process). Best-effort note on the connection row so
    # the status dot goes orange, then the caller re-raises for the job retry.
    def record_unexpected(doing, error)
      Rails.logger.error("Nightscout #{doing} crashed: #{error.class}: #{error.message}")
      @connection.update(status: "unreachable",
                         last_error: "The last #{doing} hit a snag and will be retried. (#{error.class.name})")
    rescue StandardError
      nil
    end
  end
end
