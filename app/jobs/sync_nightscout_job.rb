class SyncNightscoutJob < ApplicationJob
  queue_as :default

  # Three refusals in a row is enough to believe an instance has gone away, and
  # half an hour is short enough that nobody notices the wait once it comes
  # back — the first answer resets the count and the poll snaps back to five
  # minutes (SPEC §5.5). Standing down costs one SELECT.
  BACKOFF_AFTER = 3
  BACKOFF_FOR = 30.minutes

  # Serialized with BackfillJob through the shared group: the two must never
  # import at the same time. A sync enqueued during a backfill waits its turn
  # and then runs — harmless, since imports are idempotent upserts.
  #
  # The duration is what a semaphore left behind by a killed process costs, and
  # it only has to outlast the slowest real run — a deep sweep or a backfill,
  # both minutes. At the five-minute poll it deliberately outlasts the interval
  # instead: a quarter of an hour of standing still is three missed polls,
  # where the two hours this used to be would have been twenty-four.
  limits_concurrency to: 1, key: "nightscout", group: "nightscout", duration: 15.minutes

  # `depth` is a string because it comes out of `config/recurring.yml` and out
  # of a serialized job argument. Fast is the five-minute poll; deep is the
  # six-hourly sweep, and what "Refresh now" asks for; chase is the one extra
  # fast run the previous run asked for, timed to the reading due next
  # (`Nightscout::Chase`, SPEC §5.5).
  def perform(depth = "fast")
    if depth.to_s == "chase"
      Nightscout::Chase.begin!
      depth = "fast"
    end

    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    # The overlap after a switch to Default is over: the row was kept only so
    # nothing fell between the two sources during the handover (SPEC §5.9). It
    # goes without another fetch - there is nothing left to fetch it for.
    return connection.destroy if past_deadline?(connection)

    resume_walk_that_was_killed

    # A backfill is already walking the whole history; syncing on top of it
    # would just duplicate the requests.
    return if Nightscout::Backfill.running?

    # The sweep never stands down: it is four requests a day whatever the
    # instance is doing, and it is what notices that a Nightscout came back
    # overnight when the poll had already given up on it.
    return if depth.to_sym == :fast && backing_off?(connection)

    synced = Nightscout::Sync.new(connection, depth: depth).run

    # The deadline can pass while the run is in flight, and the point of the
    # overlap is that the last sync before it ends actually happens.
    return connection.destroy if past_deadline?(connection)

    # A run that landed a reading knows when the next is due, and a run that
    # found nothing may be a minute early. A failed run plans nothing: the
    # backoff owns an instance that is not answering.
    chase! if synced
  end

  private

  # A walk whose process was killed leaves its line saying "running", and this
  # job stands aside for that line, so no new reading would arrive until the
  # line was forgotten six hours later and the history buttons would say "still
  # bringing history across" all that time (SPEC §5.4). The line is touched with
  # every window, so one that has not been for a quarter of an hour is nobody's;
  # this is the check that was standing aside, so it takes the line down and
  # queues the rest of the walk. `resume: 1` is a walk that carries on from the
  # place it saved and starts nothing from today when there is none.
  def resume_walk_that_was_killed
    gone = Nightscout::Backfill.take_down_abandoned or return

    BackfillJob.perform_later(target_days: gone[:target] || Nightscout::Backfill::TARGET_DAYS, resume: 1)
  end

  def chase!
    due = Nightscout::Chase.plan!
    self.class.set(wait_until: due).perform_later("chase") if due
  end

  def backing_off?(connection)
    connection.consecutive_failures >= BACKOFF_AFTER &&
      connection.last_checked_at.present? &&
      connection.last_checked_at > BACKOFF_FOR.ago
  end

  def past_deadline?(connection)
    connection.read_until.present? && !connection.reading?
  end
end
