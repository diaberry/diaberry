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
    def exists? = User.exists?

    # An account with no passkey is not protecting anything: there is no
    # credential to bypass. It happens when the account was made outside the
    # wizard — `dev:seed_synthetic` does exactly that — and without a way to
    # claim it the app would be unreachable, since onboarding is gone the
    # moment a user row exists.
    #
    # It cannot happen through the app: onboarding creates the user and the
    # passkey in one transaction, and Profile refuses to remove the last one.
    def unclaimed? = User.exists? && Passkey.none?

    def claimed? = Passkey.exists?

    # Removes the account and every day of data in it, then reclaims the space
    # so the file on disk no longer holds what was deleted (SPEC §6.5).
    def erase!
      ActiveRecord::Base.transaction do
        ActiveStorage::Attachment.find_each(&:purge)
        ActiveStorage::Blob.find_each(&:purge)
        ERASED_IN_ORDER.each(&:delete_all)
        restart_ids
      end

      Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)
      vacuum!
      true
    end

    def vacuum!
      ActiveRecord::Base.connection.execute("VACUUM")
    rescue ActiveRecord::StatementInvalid => e
      Rails.logger.warn("VACUUM skipped: #{e.message}")
    end

    private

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
