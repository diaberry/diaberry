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

    # How far back a poll will reach to catch the loop's numbers up after the
    # instance failed to answer for devicestatus (SPEC §5.5). Three days is
    # about 1,700 documents, two pages: a catch-up, not a walk. A stretch older
    # than this is one a re-import of the history can still fetch (SPEC §5.4,
    # the instance keeps about a month); the poll will not.
    ON_BOARD_CATCH_UP = 3.days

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
      started = Time.current
      from = window_start
      to = started + 1.hour
      known = on_board_known_until

      @importer.import_entries(from: from, to: to)
      @importer.import_treatments(from: from, to: to)
      @importer.import_on_board(from: on_board_window_start(from, known), to: to)
      # A basal profile moves when a person edits one, a few times a year. The
      # sweep refreshing it four times a day is plenty; the poll asking too
      # would be 288 requests a day for a document that did not change.
      @importer.import_basal_profiles unless fast?
      @importer.recompute_touched_days

      @connection.update!(status: "ok", auth_kind: @importer.auth_kind,
                          last_synced_at: Time.current, last_checked_at: Time.current,
                          consecutive_failures: 0, last_error: nil,
                          on_board_synced_at: on_board_mark(started, known, from))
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

      last_synced_at - overlap
    end

    def overlap = fast? ? FAST_OVERLAP : OVERLAP

    # The loop's numbers are the one collection whose failure does not fail the
    # sync (SPEC §5.8), so `last_synced_at` moves on whether they arrived or
    # not, and the next window would start after the hole. This is the mark that
    # stays behind instead: the moment up to which devicestatus is known to be
    # complete. A connection from before the mark existed has none, and is owed
    # no more than `last_synced_at`.
    def on_board_known_until
      @connection.on_board_synced_at || @connection.last_synced_at
    end

    # The normal window, or further back when a run left a hole: from the last
    # good answer, less the same overlap, but never past `ON_BOARD_CATCH_UP`.
    def on_board_window_start(from, known)
      return from if known.nil?

      [ from, [ known - overlap, ON_BOARD_CATCH_UP.ago ].max ].min
    end

    # Where the mark stands after this run. An answer — even an empty one, even
    # a 404 — carries it to the moment the run began (not to when it ended,
    # which would skip what arrived while it was reading). No answer leaves it
    # where it was; and a first run, with nothing known, pins it to the start of
    # the window it could not read, so the next poll goes back for all of it.
    def on_board_mark(started, known, from)
      @importer.on_board_failed? ? (known || from) : started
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
