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

    # How long the place a walk got to is trusted. Past it the walk starts from
    # today again, as it always did: a week is long enough to come back to a
    # failed import, and short enough that what the place stands for is not
    # something other things have since changed.
    RESUME_FOR = 7.days

    # A walk that resumes reaches this far past the edge it carries on from, so
    # that whatever a window boundary fell between is fetched twice rather than
    # not at all. Every import is an idempotent upsert; an overlap costs nothing.
    RESUME_OVERLAP = 1.minute

    PROGRESS_KEY = "diaberry:backfill:progress".freeze
    PROGRESS_TTL = 6.hours

    # A walk touches its line (`updated_at`) with every window it finishes, which
    # is seconds apart, so a line that says "running" and has not been touched
    # for this long belongs to a walk that is gone: its process was killed, and a
    # killed process cannot say so (SPEC §5.4). A quarter of an hour is what the
    # lock `BackfillJob` and `SyncNightscoutJob` share lets a holder go after, so
    # it already outlasts anything a live walk does between two windows.
    STALLED_AFTER = 15.minutes

    # The stretch of history a walk has already brought across: everything from
    # `older` to `newer`, as of `saved_at` (SPEC §3.3, §5.4). The walk goes
    # backwards from now, so `older` is how far it has got and `newer` is where
    # it began; both, because the instance goes on receiving readings after the
    # walk began, and a run that jumped straight to `older` would leave them to
    # the live sync, which reaches back only a couple of days.
    Span = Data.define(:newer, :older, :saved_at) do
      # What the connection remembers, or nil when there is nothing to carry on
      # from: no place saved, one that cannot be read, or one more than
      # `RESUME_FOR` old.
      def self.for(connection, now: Time.current)
        raw = connection&.backfill_span
        return unless raw.is_a?(Hash)

        span = new(**raw.slice("newer", "older", "saved_at").transform_keys(&:to_sym)
                        .transform_values { Time.iso8601(it) })
        span if span.older <= span.newer && span.saved_at > now - RESUME_FOR
      rescue ArgumentError, TypeError
        nil
      end

      def dump
        { "newer" => newer.utc.iso8601(3), "older" => older.utc.iso8601(3),
          "saved_at" => saved_at.utc.iso8601(3) }
      end

      # Where a walk standing at `window_end` asks next: straight past what is
      # already in, once it has reached it.
      def skip(window_end)
        return window_end unless window_end <= newer && window_end > older

        [ window_end, older + RESUME_OVERLAP ].min
      end
    end

    # The line the screens draw. One left by a walk that is gone is not shown:
    # nothing is under way, and saying so for six hours is what this replaces.
    def self.progress
      noted = Rails.cache.read(PROGRESS_KEY)
      noted unless abandoned?(noted)
    end

    def self.running? = progress.present? && progress[:state] == "running"

    # Does the line say a walk is under way that nothing has touched for
    # `STALLED_AFTER`? Only "running" can be left like that: a walk that is
    # waiting has a try queued and a line made to outlast the wait, and the
    # others are finished. A line with no time on it (not one this class writes)
    # is believed.
    def self.abandoned?(noted = Rails.cache.read(PROGRESS_KEY))
      noted.present? && noted[:state] == "running" &&
        noted[:updated_at].present? && noted[:updated_at] < STALLED_AFTER.ago
    end

    # Takes down the line of a walk that is gone, and hands it back so that the
    # caller can queue the rest (what the walk was asked for is on it). Nil when
    # there is no such line, which is nearly always.
    def self.take_down_abandoned
      noted = Rails.cache.read(PROGRESS_KEY)
      return unless abandoned?(noted)

      clear_progress
      noted
    end

    # Stopped for want of an answer, with a try queued to pick it up again. Not
    # a walk that is under way (the live sync is not held off) and not a failed
    # one (nothing on screen says it could not reach Nightscout, because
    # nothing has given up yet).
    def self.waiting? = progress.present? && progress[:state] == "waiting"

    # Is there a place in `connection`'s history to carry on from?
    def self.resumable?(connection) = Span.for(connection).present?

    def self.clear_progress = Rails.cache.delete(PROGRESS_KEY)

    # "Try now" on a walk that is waiting (SPEC §5.4): from this moment it is a
    # walk under way, so that a second press and every screen see that and not
    # a pause, and the sync stands aside as it does for any walk. Returns how
    # far the walk was asked to go, for the new one to be asked for the same,
    # or nil when no walk was waiting (a press that came too late).
    def self.begin_again
      current = progress
      return unless current.present? && current[:state] == "waiting"

      Rails.cache.write(PROGRESS_KEY, current.except(:resume_at, :error).merge(state: "running", updated_at: Time.current),
                        expires_in: PROGRESS_TTL)
      current[:target]
    end

    # `resume_in:` is how long from now someone has promised to try again, if
    # anyone has. A walk that stops for want of an answer says "waiting" rather
    # than "failed" when it is given one, and `resuming?` tells the caller to
    # keep the promise (BackfillJob).
    def initialize(connection, client: nil, user: User.sole_user, capabilities: nil,
                   target_days: TARGET_DAYS, resume_in: nil)
      @connection = connection
      @user = user
      @target_days = target_days
      @resume_in = resume_in
      @resume_at = nil
      @resuming = false
      @covered = 0
      # Asked again on a request that got no answer: a walk is hundreds of
      # requests, and one that fails must not undo the rest (SPEC §5.4).
      @importer = Importer.new(connection, client: client, user: user, capabilities: capabilities,
                                           retry_pauses: Client::RETRY_PAUSES)
    end

    # Did the walk stop for want of an answer, and publish that it is waiting?
    def resuming? = @resuming

    # When it said it would try again. The try that is queued carries this, and
    # a try that finds the line saying something else has been overtaken by a
    # press of "Try now" (BackfillJob).
    attr_reader :resume_at

    def run
      @covered = 0
      publish(state: "running", days: 0)
      @importer.import_basal_profiles

      finish = Time.current + 1.day
      span = Span.for(@connection)
      # A walk is resumable from the moment it begins, with nothing in its
      # stretch yet: one that stops inside its first window has finished none,
      # and would otherwise leave nothing to carry on from.
      remember(finish, finish, nil) if span.nil?
      window_end = finish
      empty_windows = 0
      # Counting only this run, a resumed walk that found nothing in the old
      # windows it was left with would say the source is empty, about someone
      # whose last weeks came across fine. What is already in the diary is the
      # answer to "was there anything".
      any_data = span.present? && (GlucoseReading.exists? || Treatment.exists?)

      while @covered < @target_days
        return stand_down if Account.gone?(@user)

        window_end = span.skip(window_end) if span
        window_start = window_end - WINDOW_DAYS.days
        # Between where this run began and where the saved stretch ends, the
        # window is as long as that stretch, not a week.
        bridging = span.present? && window_end > span.newer
        window_start = [ window_start, span.newer - RESUME_OVERLAP ].max if bridging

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
        # What arrived since the walk began is empty as often as not, and says
        # nothing about whether the history has ended.
        empty_windows = got_something ? 0 : empty_windows + 1 unless bridging

        @importer.recompute_touched_days
        window_end = window_start
        @covered = ((finish - window_end) / 1.day).round
        remember(finish, window_start, span)
        publish(state: "running", days: [ @covered, @target_days ].min)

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
        oldest_data_at: oldest,
        backfill_span: nil
      )

      # The Default-mode history import borrows an address and a secret for one
      # walk and hands them back: "When the import finishes we delete these two
      # from Diaberry." A failed walk keeps the row, because that is what the
      # person edits to try again.
      @connection.destroy if @connection.forget_after_import
    end

    # Every window that finishes moves the place the walk will carry on from,
    # after its day totals are rebuilt, so what is saved is what is true. A
    # resumed walk's first windows run from today down to the stretch it was
    # left with; once they meet it, the two are one stretch, and the walk's
    # oldest edge is the old one's until it goes past it.
    def remember(finish, window_start, resumed_from)
      older = resumed_from && window_start <= resumed_from.newer ? [ window_start, resumed_from.older ].min : window_start
      @connection.update_columns(backfill_span: Span.new(newer: finish, older: older, saved_at: Time.current).dump)
    end

    # The walk stops here and the place it got to stays. A wrong secret, a path
    # that is not there and anything else Nightscout answered with are the
    # person's to look at; only a Nightscout that could not be reached is worth
    # trying again by itself, and only when someone has promised to
    # (`resume_in`).
    def fail_with(status, error)
      @connection.update!(status: status, last_error: error.message)
      if @resume_in && error.is_a?(Transient)
        @resuming = true
        @resume_at = Time.current + @resume_in
        publish(state: "waiting", days: [ @covered, @target_days ].min, error: error.message,
                resume_at: @resume_at)
      else
        publish(state: "failed", days: 0, error: error.message)
      end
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

    def publish(state:, days:, error: nil, resume_at: nil)
      # A line that says a try is queued has to outlast the wait, or the screens
      # go back to saying nothing is happening while the walk is only waiting.
      lifetime = resume_at ? PROGRESS_TTL + @resume_in : PROGRESS_TTL
      Rails.cache.write(PROGRESS_KEY,
                        { state: state, days: days, target: @target_days, error: error,
                          resume_at: resume_at, updated_at: Time.current }.compact,
                        expires_in: lifetime)
    end
  end
end
