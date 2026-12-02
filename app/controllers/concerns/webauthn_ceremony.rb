# Shared plumbing for the two WebAuthn ceremonies. The gem does the
# cryptography; this only stashes the challenge and hands back plain JSON.
#
# Both ceremonies ask the browser for user verification (`required`), and every
# `verify` that answers one passes `user_verification: true`: asking is not
# checking, and the gem only looks at the flag when it is told to. A passkey
# on an authenticator that noticed a touch but not the person is refused
# (SPEC §6.1).
module WebauthnCeremony
  extend ActiveSupport::Concern

  CHALLENGE_KEY = :webauthn_challenge

  # A registration that has to be vouched for runs two ceremonies side by side,
  # and the second must not overwrite the first's challenge: the proof's own
  # lives here (PasskeysController, SPEC §6.1).
  PROOF_KEY = :webauthn_proof_challenge

  private

  def creation_options(handle:, name:, exclude: [])
    options = WebAuthn::Credential.options_for_create(
      user: { id: handle, name: name.presence || "Diaberry", display_name: name.presence || "Diaberry" },
      exclude: exclude,
      authenticator_selection: { resident_key: "required", user_verification: "required" }
    )
    session[CHALLENGE_KEY] = options.challenge
    options
  end

  def request_options(key: CHALLENGE_KEY)
    options = WebAuthn::Credential.options_for_get(user_verification: "required")
    session[key] = options.challenge
    options
  end

  def submitted_credential
    payload = params[:credential]
    return nil if payload.blank?
    WebAuthn::Credential.from_create(JSON.parse(payload))
  rescue JSON::ParserError, TypeError
    nil
  end

  def submitted_assertion(param = :credential)
    payload = params[param]
    return nil if payload.blank?
    WebAuthn::Credential.from_get(JSON.parse(payload))
  rescue JSON::ParserError, TypeError
    nil
  end

  def stashed_challenge(key = CHALLENGE_KEY) = session.delete(key)
end
