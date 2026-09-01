module Nightscout
  # The incremental sync, at two depths (SPEC §5.5).
  #
  # The **fast poll** runs every five minutes and overlaps the previous run by
  # a quarter of an hour — enough for a document that arrived a moment late,
  # and no more. At this cadence a six-hour overlap would re-read and re-upsert
  # the same window some seventy times over, which is the one thing a poll this
  # frequent must not do.
  #
  # The **deep sweep** runs four times a day and is the run this class used to
  # be: six hours of overlap and the basal profiles with it, so a phone that
  # was offline all evening is still caught.
  class Sync
    # How often the scheduled poll actually runs, and how often the sweep does.
    # `config/recurring.yml` is what drives the scheduler; these are the same
    # two numbers where Ruby needs them — the loop light's thresholds and the
    # copy that tells a person the cadence. A test fails if they drift apart.
    EVERY = 5.minutes
    SWEEP_EVERY = 6.hours

    OVERLAP = 6.hours
    FAST_OVERLAP = 15.minutes
    FIRST_RUN_REACH = 2.days

    DEPTHS = %i[fast deep].freeze

    # Deep is what a caller gets by asking for nothing: the full run is the
    # safe one, and skipping work is the thing that has to be requested.
    def initialize(connection, depth: :deep, client: nil, user: User.sole_user, capabilities: nil)
      @connection = connection
      @user = user
      @depth = depth.to_sym
      raise ArgumentError, "unknown sync depth #{depth.inspect}" unless DEPTHS.include?(@depth)

      @importer = Importer.new(connection, client: client, user: user, capabilities: capabilities)
    end

    def fast? = @depth == :fast

    def run
      from = window_start
      to = Time.current + 1.hour

      @importer.import_entries(from: from, to: to)
      @importer.import_treatments(from: from, to: to)
      @importer.import_on_board(from: from, to: to)
      # A basal profile moves when a person edits one, a few times a year. The
      # sweep refreshing it four times a day is plenty; the poll asking too
      # would be 288 requests a day for a document that did not change.
      @importer.import_basal_profiles unless fast?
      @importer.recompute_touched_days

      @connection.update!(status: "ok", auth_kind: @importer.auth_kind,
                          last_synced_at: Time.current, last_checked_at: Time.current,
                          consecutive_failures: 0, last_error: nil)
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

    # A first run has no previous sync to overlap from, so there is no short
    # window to be fast about: both depths reach back the same couple of days.
    def window_start
      last_synced_at = @connection.last_synced_at
      return FIRST_RUN_REACH.ago - OVERLAP if last_synced_at.nil?

      last_synced_at - (fast? ? FAST_OVERLAP : OVERLAP)
    end

    # A failed sync never reaches the user as an error page: the profile page
    # shows the status dot and the diary keeps serving what it already has.
    #
    # It also counts, because at five-minute polling an instance that has gone
    # away would otherwise be asked 288 times a day for nothing. The count is
    # what the job's backoff gate reads; a success clears it.
    def record_failure(status, error)
      @connection.update!(status: status, last_error: error.message,
                          last_checked_at: Time.current,
                          consecutive_failures: @connection.consecutive_failures + 1)
      Rails.logger.warn("Nightscout sync failed: #{error.message}")
      false
    end

    # Not a Nightscout answer but a bug or environment failure (a locked
    # database, a killed process). Best-effort note on the connection row so
    # the status dot goes orange, then the caller re-raises for the job retry.
    #
    # Deliberately not counted as a refusal: the retry machinery owns this
    # case, and backing the poll off for something on this side of the wire
    # would punish the instance for our own crash.
    def record_unexpected(doing, error)
      Rails.logger.error("Nightscout #{doing} crashed: #{error.class}: #{error.message}")
      @connection.update(status: "unreachable", last_checked_at: Time.current,
                         last_error: "The last #{doing} hit a snag and will be retried. (#{error.class.name})")
    rescue StandardError
      nil
    end
  end
end
