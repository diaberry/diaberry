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

    def initialize(state, credential:, challenge:, user_agent: nil)
      @state = state
      @credential = credential
      @challenge = challenge
      @user_agent = user_agent
    end

    def run
      return Result.new(error: "Diaberry already has an account.") if User.exists?
      return Result.new(error: "That did not complete. Try again.") if @credential.nil? || @challenge.blank?

      @credential.verify(@challenge)

      user = nil
      passkey = nil
      ActiveRecord::Base.transaction do
        user = create_user
        attach_photo(user)
        passkey = create_passkey(user)
        create_connection(user)
        Tag.seed_library!
      end

      BackfillJob.perform_later if user.nightscout_connection.present?
      Result.new(user: user, passkey: passkey)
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
        diabetes_type: @state.diabetes_type.presence,
        diagnosis_year: @state.diagnosis_year.presence,
        units: @state.units,
        low_mgdl: @state.low_mgdl,
        high_mgdl: @state.high_mgdl,
        timezone: resolved_timezone,
        webauthn_id: @state.webauthn_id
      )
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

    def create_connection(user)
      return if @state.nightscout_url.blank?
      user.create_nightscout_connection!(
        url: @state.nightscout_url,
        api_secret: @state.nightscout_secret,
        auth_kind: @state.nightscout_auth_kind,
        status: @state.nightscout_status.presence || "unverified",
        empty_source: !!@state.nightscout_empty,
        timezone: @state.nightscout_timezone
      )
    end

    # The browser's own zone, with Nightscout's as a fallback (SPEC §4.4).
    def resolved_timezone
      [ @state.timezone, @state.nightscout_timezone ].compact_blank.find do |zone|
        ActiveSupport::TimeZone[zone].present?
      end || "UTC"
    end
  end
end
