# The single account, as a whole: the states it can be in and the one
# irreversible thing that can be done to it.
module Account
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

    # Everything, in one place, so there is no chance of leaving a table behind.
    # Children before parents, credentials before the account they belong to,
    # and the account last.
    ERASED_IN_ORDER = [
      DayTag, DayStat, GlucoseReading, Treatment, OnBoardSample, DeviceStatusDocument,
      BasalProfile, RevealLink, Share, UploadCredential,
      Question, Appointment, Report, Tag, Device, Passkey, NightscoutConnection, User
    ].freeze

    # Removes the account and every day of data in it, then reclaims the space
    # so the file on disk no longer holds what was deleted (SPEC §6.5).
    def erase!
      ActiveRecord::Base.transaction do
        ActiveStorage::Attachment.find_each(&:purge)
        ActiveStorage::Blob.find_each(&:purge)
        ERASED_IN_ORDER.each(&:delete_all)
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
  end
end
