module Diary
  # Why a window came back empty (SPEC §8.2). One panel serves several
  # silences and they are not the same thing. An account with nothing in it is
  # waiting for a first reading; a window paged back past the start of the
  # history is waiting for nothing at all. Telling the second one that "Trio
  # sends a reading every few minutes" promises an arrival that is never
  # coming, and the person sits there watching for it (2026-09-12).
  #
  # This asks only the aggregate table, and only when a window is empty — two
  # min/max over one row per day, never the readings (SPEC §11).
  class EmptyState
    def self.for(window, user: Current.user) = new(window, user: user)

    def initialize(window, user: Current.user)
      @window = window
      @user = user
    end

    def any_history? = first_day.present?

    # The window runs entirely before the first day there is anything for.
    def before_start? = paged_back? && @window.end_date < first_day

    # And entirely after the last — someone who stopped uploading in March,
    # paging around June.
    def after_end? = paged_back? && @window.start_date > last_day

    # A hole with history on both sides of it.
    def gap? = paged_back? && !before_start? && !after_end?

    # True when any of the three speak, so the panel can ask once.
    def paged_back?
      # A *current* window with history behind it is a CGM that stopped this
      # week. That is a live problem with a live answer — the connection's own
      # status line and "Check again" — not a date to be told about.
      !@window.current? && any_history? && settled?
    end

    def first_day = history.first_day
    def last_day  = history.last_day

    # A window of the same length that begins where the history does.
    def first_day_params = { length: @window.days, start: first_day.iso8601 }

    # And one that ends where it does, so the page it lands on is full rather
    # than empty from its second day on.
    def last_day_params
      { length: @window.days, start: (last_day - (@window.days - 1)).iso8601 }
    end

    # What the panel's copy depends on, for the diary's etag: the first day
    # walks backwards while a sidecar import is still fetching older windows.
    def cache_key = [ history.cache_key, settled? ]

    private

    # A half-walked import has a first day that moves every few seconds, and
    # naming it would be a promise the next sweep breaks. Every failure path in
    # `Nightscout::Backfill` writes the failure to the connection row before it
    # gives up, so the row's status is the durable answer — the progress cache
    # entry expires six hours later, and the question outlives it.
    #
    # And a walk that is waiting to try again is half-walked in just that way,
    # whatever the status row says: the live sync may have got through since,
    # and left it "ok" while the history is still short of where it will be.
    def settled? = connection.nil? || (connection.status == "ok" && !Nightscout::Backfill.waiting?)

    def connection = @user&.nightscout_connection

    def history = Current.history
  end
end
