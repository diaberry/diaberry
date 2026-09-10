# Moving between the two doors, in either direction (SPEC §5.9).
#
# Neither direction throws anything away. Going to Default keeps the Nightscout
# row reading, because the AID has not uploaded yet and a gap in the diary is
# the one thing a handover must not produce; going back to Sidecar keeps the
# upload password and the follower list, so trying the other mode and changing
# your mind costs nothing.
module Beacon
  module ModeSwitch
    # How long both sources run at once, from the first upload. Long enough for
    # anything else that still writes to Nightscout - a second CGM uploader, a
    # bridge - to show up in a week of ordinary life.
    OVERLAP = 7.days

    class << self
      # Returns the plaintext password when it had to mint one, so the panel can
      # show it the once. Nil when a password already exists: it was shown when
      # it was minted and the server cannot produce it again. A row the wizard
      # left pending - Trio was connected on the connect step, then the person
      # went Sidecar - is claimed here rather than left to be refused: the
      # phone already holds that password, and this switch is what makes it
      # the account's.
      def to_default!(user)
        password = mint_unless_claimed
        user.update!(source_mode: "default")
        password
      end

      def to_sidecar!(user)
        user.update!(source_mode: "sidecar")
      end

      # Called by the write door the first time an upload lands (SPEC §5.10).
      # The deadline is set once: a second upload must not push it out, or the
      # overlap would never end for someone who uploads every five minutes.
      def first_upload_arrived!(user)
        connection = user.nightscout_connection
        return if connection.nil? || connection.read_until.present?

        connection.update!(read_until: OVERLAP.from_now)
      end

      # "Stop reading now": the overlap was a courtesy, and it is the owner's to
      # cut short.
      def stop_reading!(user)
        user.nightscout_connection&.update!(read_until: Time.current)
      end

      private

      def mint_unless_claimed
        existing = UploadCredential.first
        if existing
          existing.claim!
          return nil
        end

        UploadCredential.mint!(claimed: true).last
      end
    end
  end
end
