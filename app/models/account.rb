# The single account, as a whole: the states it can be in and the one
# irreversible thing that can be done to it.
module Account
  # Everything there is, in the order it has to go (SPEC §6.5, §10.5). One list,
  # read by `Account.erase!` and by `dev:reset` alike, because two lists are how
  # the production one came to miss seven tables: the Therapy sheet and its
  # history, every experiment, every ignored pattern and every home and trip
  # outlived a screen that said *"Everything is gone."*
  #
  # A list rather than "every model" because the order is load-bearing. Foreign
  # keys are enforced and `delete_all` does not cascade, so children go before
  # the parents they point at (a sheet's settings, presets and changes before
  # the sheet, day tags before tags), credentials before the account they
  # belong to, and the account last. `test/models/dev_seed_test.rb` holds the
  # list against every model there is, so a table added without a line here
  # fails the suite instead of surviving an erase.
  ERASED_IN_ORDER = [
    DayTag, Tag, DayStat, GlucoseReading, Treatment, OnBoardSample,
    DeviceStatusDocument, BasalProfile, Question, Appointment, Report,
    Experiment, PatternMute, Therapy::Change, Therapy::Setting,
    Therapy::Preset, Therapy::Sheet, Share, Device, Passkey,
    NightscoutConnection, RevealLink, UploadCredential, ZonePeriod, User
  ].freeze

  class << self
    # An account with no passkey is not protecting anything: there is no
    # credential to bypass. It happens when the account was made outside the
    # wizard — `dev:seed_synthetic` does exactly that — and without a way to
    # claim it the app would be unreachable, since onboarding is gone the
    # moment a user row exists.
    #
    # It cannot happen through the app: onboarding creates the user and the
    # passkey in one transaction, and Profile refuses to remove the last one.
    def unclaimed? = User.exists? && Passkey.none?

    # Whether the account `user` belonged to has been erased. A walk over the
    # wire is minutes of waiting on Nightscout, and an erase can land in any of
    # them: what is running has to stand down rather than write its window into
    # a diary that was just emptied (SPEC §6.5). The id alone would not say,
    # because ids start from one again, so the account's own random id is
    # checked too — a new account made a moment later is not the one that
    # walk was for.
    def gone?(user)
      user.present? && !User.exists?(id: user.id, webauthn_id: user.webauthn_id)
    end

    # Removes the account and every day of data in it, and the copies of it
    # this server can see: the cache, the queued jobs, the snapshots, the
    # backup archives and the diary a restore set aside, on the volume. Then
    # reclaims the space, so the files on disk no longer hold what was deleted
    # (SPEC §6.5).
    #
    # Returns the copies it could not remove, as labels, and an empty list when
    # nothing was left. What sits off the server is out of its reach.
    def erase!
      ActiveRecord::Base.transaction do
        ActiveStorage::Attachment.find_each(&:purge)
        ActiveStorage::Blob.find_each(&:purge)
        ERASED_IN_ORDER.each(&:delete_all)
        restart_ids
      end

      Rails.cache.clear
      clear_queue
      vacuum!
      Copies.new.remove
    end

    # Once per database file, so the diary, the cache and the queue are three
    # passes in production, where they are three files (`config/database.yml`),
    # and one everywhere else. `VACUUM` rewrites the file without the pages
    # that held what was deleted, and in WAL mode those pages can still sit in
    # the `-wal` beside it until it is checkpointed, so the checkpoint is the
    # half that matters.
    def vacuum!
      databases.each { tidy(it) }
    end

    private

    def databases
      [ ActiveRecord::Base, SolidCache::Record, SolidQueue::Record ]
        .uniq { it.connection_pool.db_config.database }
    end

    # Neither statement can run inside a transaction, which is every test, so
    # each says which database it skipped rather than failing an erase whose
    # rows are already gone.
    def tidy(record)
      name = record.connection_pool.db_config.name
      record.with_connection do |connection|
        attempt(name, "VACUUM") { connection.execute("VACUUM") }
        attempt(name, "WAL checkpoint") do
          busy = connection.select_value("PRAGMA wal_checkpoint(TRUNCATE)")
          Rails.logger.warn("WAL checkpoint incomplete on #{name}: a reader held it open") if busy.to_i == 1
        end
      end
    end

    def attempt(name, what)
      yield
    rescue ActiveRecord::StatementInvalid => e
      Rails.logger.warn("#{what} skipped on #{name}: #{e.message}")
    end

    # What has not started yet, and what already finished, and nothing else.
    # A claimed execution is a job that is running right now and the supervisor
    # is the one that knows it, and the recurring tasks are the schedule
    # (`config/recurring.yml`), which has to survive: the next sync tick finds
    # no account and returns. Development and test have no queue to clear.
    #
    # Blocked goes first, and the order matters: discarding a ready job that
    # holds a concurrency lock (BackfillJob, SyncNightscoutJob) promotes the next
    # blocked job into a fresh ready row, and Solid Queue 1.7 deliberately leaves
    # rows newer than its snapshot alone. Blocked last, a queued backfill would
    # outlive the erase.
    def clear_queue
      return unless ActiveJob::Base.queue_adapter_name == "solid_queue"

      [ SolidQueue::BlockedExecution, SolidQueue::ReadyExecution,
        SolidQueue::ScheduledExecution, SolidQueue::FailedExecution ].each(&:discard_all_in_batches)
      SolidQueue::Job.clear_finished_in_batches(finished_before: Time.current)
    rescue StandardError => e
      Rails.logger.warn("Queue not cleared: #{e.class}")
    end

    # SQLite remembers the highest id each table ever handed out, so without
    # this the first tag of a fresh diary would be number 4,000 and say how much
    # the last one held. Inside the transaction that empties the tables, so the
    # counters and the rows go together or not at all.
    def restart_ids
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql_array(
          [ "DELETE FROM sqlite_sequence WHERE name IN (?)", ERASED_IN_ORDER.map(&:table_name) ]
        )
      )
    end
  end
end
