module Beacon
  # The credential the wizard mints before an account exists, and what happens
  # to what it let in (SPEC §3.13).
  #
  # A phone can be uploading before the last onboarding question is answered,
  # which is the whole point - but it means readings can exist with nobody to
  # own them. Two things end that: restarting the wizard from the beginning,
  # and a week going by with nobody finishing it.
  #
  # Both discard the **data as well as the credential**. Before an account
  # exists nothing else could have written those rows, so there is no case
  # where they belong to somebody: they are the abandoned half of a setup that
  # never happened.
  module PendingCredential
    UNCLAIMED_FOR = 7.days

    DATA = [ DayTag, DayStat, GlucoseReading, Treatment, OnBoardSample,
             DeviceStatusDocument, BasalProfile ].freeze

    class << self
      def row = UploadCredential.find_by(claimed_at: nil)

      # Everything the pending credential let in, and the credential itself.
      # Refuses outright once an account exists: after that the rows are
      # somebody's data whatever state a leftover credential is in.
      def discard!
        return false if User.exists?

        ActiveRecord::Base.transaction do
          DATA.each(&:delete_all)
          UploadCredential.where(claimed_at: nil).destroy_all
        end
        Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)
        true
      end

      # The nightly sweep's version: only once the wizard has plainly been
      # abandoned.
      def discard_if_abandoned!
        credential = row
        return false if credential.nil? || credential.created_at > UNCLAIMED_FOR.ago

        discard! || credential.destroy.present?
      end
    end
  end
end
