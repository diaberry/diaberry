class BackfillJob < ApplicationJob
  queue_as :backfill

  # One Nightscout conversation at a time — shared with SyncNightscoutJob via
  # the group, so a sync and a backfill can never import concurrently. When the
  # duration expires, Solid Queue assumes the holder died and lets the next job
  # in — so it must outlast a real backfill (minutes, even paging years) and no
  # more than that, which is the same quarter of an hour the sync job holds.
  limits_concurrency to: 1, key: "nightscout", group: "nightscout", duration: 15.minutes

  # What a walk waits before picking itself up again when Nightscout could not
  # be reached, one entry per try, and what it waits after the list runs out
  # (SPEC §5.4). The people this is for will not know there is anything to
  # press, so it keeps at it: a few quick tries for the instance that was only
  # restarting, then longer ones for the one that is down for the day. It stops
  # trying three days after the walk was asked for, and then the failure is
  # shown as a failure; a person can start it again by hand whenever they like,
  # and it carries on from where it stopped.
  RESUME_AFTER = [ 5.minutes, 15.minutes, 45.minutes, 2.hours, 6.hours ].freeze
  RESUME_THEREAFTER = 12.hours
  KEEP_TRYING_FOR = 3.days

  # `resume` is which try this is: 0 for a walk someone asked for, 1 and up for
  # the ones it queued for itself. `give_up_at` is when the three days end; the
  # first walk fixes it and every resume carries it on. `due_at` is when this
  # try was promised, which is how it knows whether it still is the next one.
  def perform(target_days: Nightscout::Backfill::TARGET_DAYS, resume: 0, give_up_at: nil, due_at: nil)
    connection = User.sole_user&.nightscout_connection
    return if connection.nil?

    if resume.positive?
      # Somebody pressed "Try now" and a walk of its own is under way, or has
      # failed again and promised a later try of its own: this one is a second
      # chain, and would run a try beside it whenever it came due.
      return if Nightscout::Backfill.running? || overtaken?(due_at)

      # A resume is the rest of a walk. By the time it comes due the walk may
      # have been finished by hand, or started over from a changed address, and
      # then there is no rest: starting again from today would be a second walk.
      unless Nightscout::Backfill.resumable?(connection)
        Nightscout::Backfill.clear_progress if Nightscout::Backfill.waiting?
        return
      end
    end

    give_up_at ||= KEEP_TRYING_FOR.from_now
    wait = RESUME_AFTER.fetch(resume, RESUME_THEREAFTER)
    wait = nil if Time.current + wait > give_up_at

    walk = Nightscout::Backfill.new(connection, target_days: target_days, resume_in: wait)
    walk.run
    return unless walk.resuming?

    self.class.set(wait_until: walk.resume_at)
        .perform_later(target_days: target_days, resume: resume + 1, give_up_at: give_up_at, due_at: walk.resume_at)
  end

  private

  # The line on screen is the promise that is current. A queued try whose own
  # promise is not that one was made before the last one, and is not wanted.
  def overtaken?(due_at)
    progress = Nightscout::Backfill.progress
    due_at.present? && progress.present? && progress[:state] == "waiting" &&
      progress[:resume_at].to_i != due_at.to_i
  end
end
