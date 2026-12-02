# Proving it is you, again, for the three things that cannot be undone by
# signing a device out afterwards: taking the whole archive, removing a way in,
# and erasing the account (SPEC §6.1).
#
# A thirty-day session is what makes this necessary. Someone holding an unlocked
# device can read your glucose — bad, and bounded — but should not be able to
# walk off with five years of it, lock you out of your own account, or wipe it.
# The device lock is the first line; this is the second, and it assumes the
# first has already been passed.
#
# The proof is a WebAuthn assertion submitted *with* the request, verified the
# same way a sign-in is, rather than a window of freshness stamped on the
# session: a window means the client cannot know whether to ask, so it either
# asks every time anyway or the server has to refuse a request it invited.
module FreshPasskey
  extend ActiveSupport::Concern
  include WebauthnCeremony

  private

  def require_fresh_passkey
    return if proved_by_passkey?

    refuse_without_passkey
  end

  # Said in the page's flash, at the top. A caller whose control sits far down
  # the page overrides this to say it beside the control (the export does).
  def refuse_without_passkey
    redirect_to profile_path, alert: passkey_refusal
  end

  # A passkey this account never registered is the one mistake a person can
  # mend on the spot: they picked the wrong one from the list their browser
  # offers. Anything else (no proof, a spent challenge) is just "again".
  def passkey_refusal
    return "That passkey is not registered here. Use the one you signed in with." if @unknown_passkey

    "That needs your passkey. Try it again and confirm with your device."
  end

  # Any of the account's credentials will do — after a recovery sign-in the only
  # one that exists may be the passkey added a minute ago, and refusing it would
  # leave the very flow this protects (a device is gone, get back in and remove
  # its passkey) with no way through.
  def proved_by_passkey?(from: :credential, challenge_key: WebauthnCeremony::CHALLENGE_KEY)
    assertion = submitted_assertion(from)
    challenge = stashed_challenge(challenge_key)
    return false if assertion.nil? || challenge.blank?

    passkey = Current.user.passkeys.find_by(external_id: assertion.id)
    if passkey.nil?
      @unknown_passkey = true
      return false
    end

    assertion.verify(challenge, public_key: passkey.public_key, sign_count: passkey.sign_count,
                     user_verification: true)
    passkey.update!(sign_count: assertion.sign_count, last_used_at: Time.current)
    true
  rescue WebAuthn::Error => e
    Rails.logger.warn("Fresh-passkey check refused: #{e.class}")
    false
  end
end
