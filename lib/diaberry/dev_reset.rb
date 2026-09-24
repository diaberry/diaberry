module Diaberry
  # What `dev:reset` empties, in the order it has to empty it (SPEC §10.5).
  #
  # A list rather than "every model", because the order is load-bearing:
  # foreign keys are enforced, so children go before their parents and
  # `delete_all` would refuse the other way round.
  #
  # A list is also a thing that drifts, and the drift is not cosmetic — the two
  # tables this had missed were the two that made the wizard **crash** rather
  # than merely look odd. A claimed `UploadCredential` outlives the account it
  # belonged to, and `mint!` then refuses on the connect step ("Diaberry holds
  # one upload password"), so a reset meant to make onboarding reachable left a
  # database onboarding could not run in. `MODELS` lives here, out of the rake
  # file, so a test can hold it against every model there is — which found two
  # more the day it was written: `Share`, and `DeviceStatusDocument`.
  module DevReset
    MODELS = [
      DayTag, Tag, DayStat, GlucoseReading, Treatment, OnBoardSample,
      DeviceStatusDocument, BasalProfile, Question, Appointment, Report,
      Experiment, PatternMute, Therapy::Change, Therapy::Setting,
      Therapy::Preset, Therapy::Sheet, Share, Device, Passkey,
      NightscoutConnection, RevealLink, UploadCredential, ZonePeriod, User
    ].freeze

    def self.call
      ActiveRecord::Base.transaction { MODELS.each(&:delete_all) }
      ActiveStorage::Attachment.delete_all
      ActiveStorage::Blob.delete_all
      Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)
    end
  end
end
