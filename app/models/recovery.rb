# The one way back in when every passkey is gone (SPEC §6.1).
#
# `bin/rails diaberry:recovery` mints the link over SSH, so this is not a back
# door: it grants nothing that SSH does not already grant. What it must not do
# is outlive the moment it was needed, because the URL lands in terminal
# scrollback, shell history and sometimes a screenshot. So the token carries a
# nonce, the nonce lives on the user, and spending the link clears it. Minting
# a new link invalidates every older one at the same time.
module Recovery
  PURPOSE = :passkey_recovery
  MAX_AGE = 15.minutes

  class << self
    def mint(user, expires_in: MAX_AGE)
      nonce = SecureRandom.hex(16)
      user.update!(recovery_nonce: nonce)
      verifier.generate({ user_id: user.id, nonce: nonce }, expires_in: expires_in)
    end

    # Returns the user and burns the link, or nil for anything that does not
    # verify: a bad signature, an expired token, a user who is gone, or a nonce
    # that has already been spent.
    def spend(token)
      payload = verifier.verified(token.to_s)&.symbolize_keys
      return nil if payload.blank?

      user = User.find_by(id: payload[:user_id])
      return nil if user.nil? || user.recovery_nonce.blank?
      return nil unless ActiveSupport::SecurityUtils.secure_compare(
        user.recovery_nonce, payload[:nonce].to_s
      )

      user.update!(recovery_nonce: nil)
      user
    end

    private

    def verifier = Rails.application.message_verifier(PURPOSE)
  end
end
