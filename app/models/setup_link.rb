# The link that opens a gated, unclaimed Diaberry (SPEC §6.1).
#
# Signed, but carrying no expiry of its own: validity also requires that no
# passkey exists yet, so every link ever minted dies at the same moment — the
# account being claimed — and none can go stale in scrollback before then.
# The link opens a door onto an empty app, and the account can only be
# created once, so the first browser to finish is the only one that can.
#
# Minted in two places that must agree: `bin/rails diaberry:setup_link`, and
# the boot-time log line that puts the same link in `docker logs`.
class SetupLink
  # A different verifier purpose from :passkey_recovery, so neither link can
  # ever be spent as the other.
  TOKEN_PURPOSE = :onboarding_setup

  class << self
    def url
      "#{origin}/setup/#{token}"
    end

    def token
      verifier.generate({ minted_at: Time.current.iso8601 })
    end

    def valid?(token)
      Passkey.none? && verifier.verified(token).present?
    end

    # One line in the server log on every boot while the app is unclaimed —
    # `docker logs diaberry` is the first thing anyone tries, so the way in
    # is there (SPEC §6.1). Log lines are root/SSH-only, the same trust
    # boundary as the rake task. On an ungated install (a tailnet) there is
    # no token to carry; the address itself is the way in.
    def announce(logger)
      return unless Passkey.none?

      # A code that was set but is too short does nothing, and a person who set
      # it should not have to wonder why the box is not there. Never the code.
      if ENV["SETUP_CODE"].present? && Diaberry.setup_code.nil?
        logger.warn "SETUP_CODE is shorter than " \
                    "#{Diaberry::SETUP_CODE_MIN_LENGTH} characters, so it is ignored."
      end

      if Diaberry.gated_setup
        logger.info "Diaberry is not set up yet. Open this link on the " \
                    "device you want it set up with (it stays valid until " \
                    "the account is claimed): #{url}"
      else
        logger.info "Diaberry is not set up yet. Open #{origin} to walk " \
                    "the setup wizard."
      end
    end

    private

    def origin = Diaberry.origin

    def verifier
      Rails.application.message_verifier(TOKEN_PURPOSE)
    end
  end
end
