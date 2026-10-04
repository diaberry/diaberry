module Nightscout
  # The initial import: walk backwards from now in 7-day windows until the
  # target is covered, or until the source plainly has nothing older
  # (SPEC §5.4).
  class Backfill
    WINDOW_DAYS = 7

    # Two weeks is what the diary needs to be worth opening, and it arrives in
    # a couple of minutes rather than an afternoon. Anything older is history,
    # and history can follow behind.
    TARGET_DAYS = 14

    # "Everything I have": ten years is past any CGM history there is, and it
    # keeps the walk bounded rather than open-ended.
    EVERYTHING = 3650

    EMPTY_WINDOW_TOLERANCE = 3

    PROGRESS_KEY = "diaberry:backfill:progress".freeze
    PROGRESS_TTL = 6.hours

    def self.progress = Rails.cache.read(PROGRESS_KEY)

    def self.running? = progress.present? && progress[:state] == "running"

    def self.clear_progress = Rails.cache.delete(PROGRESS_KEY)

    def initialize(connection, client: nil, user: User.sole_user, capabilities: nil,
                   target_days: TARGET_DAYS)
      @connection = connection
      @user = user
      @target_days = target_days
      @importer = Importer.new(connection, client: client, user: user, capabilities: capabilities)
    end

    def run
      publish(state: "running", days: 0)
      @importer.import_basal_profiles

      finish = Time.current + 1.day
      covered = 0
      empty_windows = 0
      any_data = false

      while covered < @target_days
        return stand_down if Account.gone?(@user)

        window_end = finish - covered.days
        window_start = window_end - WINDOW_DAYS.days

        found = @importer.import_entries(from: window_start, to: window_end)
        found += @importer.import_treatments(from: window_start, to: window_end)
        # Deliberately not counted towards `found`. devicestatus is kept for
        # about a month on the instances seen so far
        # (lib/reference/NIGHTSCOUT-DATA.md §8), so every window past that comes
        # back empty in one request — which is a statement about retention, not
        # about whether the day had data. The early stop stays a question about
        # readings and treatments.
        @importer.import_on_board(from: window_start, to: window_end)

        # A window counts as having data if Nightscout held anything for it —
        # readings or treatments. Judging on readings alone would stop the walk
        # early for someone whose CGM history is thin but whose pump history
        # is not.
        got_something = found.positive?

        any_data ||= got_something
        empty_windows = got_something ? 0 : empty_windows + 1

        covered += WINDOW_DAYS
        @importer.recompute_touched_days
        publish(state: "running", days: [ covered, @target_days ].min)

        break if any_data && empty_windows >= EMPTY_WINDOW_TOLERANCE
      end

      return stand_down if Account.gone?(@user)

      @importer.recompute_touched_days
      finalize(any_data)
      publish(state: "done", days: @target_days)
      any_data
    rescue Unauthorized => e
      fail_with("unauthorized", e)
    rescue Error => e
      fail_with("unreachable", e)
    rescue StandardError => e
      fail_unexpected(e)
      raise
    end

    private

    # The account was erased while the walk was under way (SPEC §6.5). There is
    # no diary to import into and no connection to record on, and the progress
    # the erase just cleared must not come back as a walk that is still running.
    def stand_down
      self.class.clear_progress
      false
    end

    def finalize(any_data)
      oldest = [ @importer.oldest_seen, GlucoseReading.minimum(:measured_at) ].compact.min
      @connection.update!(
        status: "ok",
        auth_kind: @importer.auth_kind,
        last_synced_at: Time.current,
        last_error: nil,
        empty_source: !any_data,
        oldest_data_at: oldest
      )

      # The Default-mode history import borrows an address and a secret for one
      # walk and hands them back: "When the import finishes we delete these two
      # from Diaberry." A failed walk keeps the row, because that is what the
      # person edits to try again.
      @connection.destroy if @connection.forget_after_import
    end

    def fail_with(status, error)
      @connection.update!(status: status, last_error: error.message)
      publish(state: "failed", days: 0, error: error.message)
      false
    end

    # A crash rather than a Nightscout answer. Publishing "failed" matters as
    # much as the row note: it releases running?, so a scheduled sync stops
    # standing aside and "Check again" works while the job waits to retry.
    def fail_unexpected(error)
      Rails.logger.error("Nightscout backfill crashed: #{error.class}: #{error.message}")
      message = "The import hit a snag and will be retried. (#{error.class.name})"
      @connection.update(status: "unreachable", last_error: message)
      publish(state: "failed", days: 0, error: message)
    rescue StandardError
      nil
    end

    def publish(state:, days:, error: nil)
      Rails.cache.write(PROGRESS_KEY,
                        { state: state, days: days, target: @target_days, error: error,
                          updated_at: Time.current },
                        expires_in: PROGRESS_TTL)
    end
  end
end
