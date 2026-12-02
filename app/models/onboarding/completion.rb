module Onboarding
  # The last step: everything the wizard collected becomes an account, a
  # passkey, a Nightscout connection and the default tag library — in one
  # transaction, so a failed passkey leaves nothing behind (SPEC §8.1).
  class Completion
    # The passkey travels with the user so the session the controller opens can
    # say which credential opened it (SPEC §6.1).
    Result = Struct.new(:user, :passkey, :error, keyword_init: true) do
      def ok? = user.present?
    end

    WRONG_ADDRESS = "Diaberry was set up for a different address than the one in your browser, " \
                    "so a passkey cannot be made here. Open it at the address it was set up for."

    # The staged file is unattached until the restore has used it, and the nightly
    # sweep removes such files after a day; a wizard left open that long finds it gone.
    BACKUP_GONE = "The backup file is no longer here. Go back and choose it again."

    def initialize(state, credential:, challenge:, user_agent: nil)
      @state = state
      @credential = credential
      @challenge = challenge
      @user_agent = user_agent
    end

    def run
      return Result.new(error: "Diaberry already has an account.") if User.exists?
      return Result.new(error: "That did not complete. Try again.") if @credential.nil? || @challenge.blank?

      backup = @state.berry_blob
      return Result.new(error: BACKUP_GONE) if @state.berry_staged? && backup.nil?

      @credential.verify(@challenge, user_verification: true)

      user = nil
      passkey = nil
      ActiveRecord::Base.transaction do
        user = create_user
        name_the_home
        attach_photo(user)
        passkey = create_passkey(user)
        claim_credential
        create_connection(user)
        Tag.seed_library!
      end

      # With a backup the history is the file, and the restore asks for the
      # Nightscout walk itself when it has finished, reaching as far back as
      # the file's last reading: two walks would race, and the wizard's depth
      # is a guess the file knows better than (T12).
      if backup
        Berry::Restore.enqueue(backup)
      else
        start_the_import(user)
      end
      Result.new(user: user, passkey: passkey)
    # The origin failing is not the person's doing and trying again cannot
    # mend it: the browser is on an address other than the one Diaberry was
    # configured for (APP_ORIGIN), and every passkey made here will be refused
    # until one of the two changes. Saying so is the only useful answer.
    rescue WebAuthn::OriginVerificationError
      Rails.logger.warn("Onboarding passkey refused: origin does not match APP_ORIGIN")
      Result.new(error: WRONG_ADDRESS)
    rescue WebAuthn::Error => e
      Rails.logger.warn("Onboarding passkey refused: #{e.class}")
      Result.new(error: "That passkey could not be verified. Try again.")
    rescue ActiveRecord::RecordInvalid => e
      Result.new(error: e.record.errors.full_messages.first || "Something did not fit.")
    end

    private

    def create_user
      User.create!(
        name: @state.name,
        date_of_birth: @state.date_of_birth,
        diagnosed_on: @state.diagnosed_on,
        units: @state.units,
        clock: @state.clock_choice,
        low_mgdl: @state.low_mgdl,
        high_mgdl: @state.high_mgdl,
        source_mode: @state.source_mode.presence || "sidecar",
        aid_app: @state.aid_app.presence,
        timezone: resolved_timezone,
        # Nil until the setup screen hands over: that screen is the only thing
        # allowed to decide the first session is finished (SPEC §8.1).
        setup_finished_at: nil,
        # Someone arriving with a backup has used Diaberry before and knows how
        # it works; the tour is for the first diary (SPEC §8.13).
        tour_finished_at: (Time.current if @state.berry_staged?),
        webauthn_id: @state.webauthn_id
      )
    end

    # The wizard minted a pending credential so the phone could be uploading
    # before this moment; claiming it is what makes it the account's. If it has
    # gone - a restarted wizard, a swept row - mint one rather than leave a
    # Default-mode account with no way in (SPEC §3.13).
    #
    # A Sidecar account keeps no pending row. One left behind - Trio connected
    # on the connect step, then "try Diaberry alongside Nightscout" - was a
    # password the door would refuse for ever and the profile could neither
    # show nor replace (2026-09-10). The wizard discards it at the switch; this
    # is the second net.
    def claim_credential
      unless @state.default_mode?
        UploadCredential.where(claimed_at: nil).destroy_all
        return
      end

      pending = UploadCredential.find_by(id: @state.upload_credential_id) || UploadCredential.first
      pending ? pending.claim! : UploadCredential.mint!(claimed: true)
    end

    def attach_photo(user)
      blob = @state.photo
      user.avatar.attach(blob) if blob
    end

    def create_passkey(user)
      user.passkeys.create!(
        external_id: @credential.id,
        public_key: @credential.public_key,
        sign_count: @credential.sign_count,
        nickname: Passkey.nickname_from(@user_agent)
      )
    end

    # The account's first home is written with the account, named after its
    # zone; a name picked on the units screen ("Bergen") replaces that.
    def name_the_home
      return if @state.home_city.blank? || @state.home_zone.blank?

      ZonePeriod.homes.sole.update!(city: @state.home_city) if @state.home_zone == resolved_timezone
    end

    # In Default mode the address and secret are borrowed for one history walk
    # and deleted when it ends (SPEC §5.4); in Sidecar they are the source and
    # stay.
    def create_connection(user)
      return if @state.nightscout_url.blank?
      return if @state.default_mode? && @state.import_range.blank?
      return if @state.default_mode? && @state.import_range == "none"

      user.create_nightscout_connection!(
        forget_after_import: @state.default_mode?,
        url: @state.nightscout_url,
        api_secret: @state.nightscout_secret,
        auth_kind: @state.nightscout_auth_kind,
        status: @state.nightscout_status.presence || "unverified",
        empty_source: !!@state.nightscout_empty,
        timezone: @state.nightscout_timezone
      )
    end

    # How far back to walk, from what they picked — on the import step in
    # Default mode, on the connect step in Sidecar. Nothing picked is two weeks.
    IMPORT_DAYS = { "2w" => 14, "3m" => 90 }.freeze

    def start_the_import(user)
      return if user.nightscout_connection.blank?

      BackfillJob.perform_later(target_days: import_days)
    end

    def import_days
      return Nightscout::Backfill::EVERYTHING if @state.import_range == "all"

      IMPORT_DAYS.fetch(@state.import_range, Nightscout::Backfill::TARGET_DAYS)
    end

    # The zone the units screen stored as home, else the browser's own, with
    # Nightscout's as a fallback (SPEC §4.4, §8.1).
    def resolved_timezone
      [ @state.home_zone, @state.timezone, @state.nightscout_timezone ].compact_blank.find do |zone|
        ActiveSupport::TimeZone[zone].present?
      end || "UTC"
    end
  end
end
