# Claiming an account that has no passkey (Account.unclaimed?). This is its own
# controller rather than a condition inside PasskeysController so that the one
# surface reachable without a session is explicit and easy to audit: every
# action here refuses outright unless the account really has no credential.
class ClaimsController < ApplicationController
  include WebauthnCeremony

  allow_without_session

  before_action :require_setup_authorization
  before_action :require_unclaimed_account

  rate_limit to: 10, within: 1.minute, with: -> { head :too_many_requests }

  def options
    render json: creation_options(handle: user.webauthn_id, name: user.name)
  end

  def create
    credential = submitted_credential
    challenge = stashed_challenge
    return refuse("That did not complete. Try again.") if credential.nil? || challenge.blank?

    credential.verify(challenge, user_verification: true)
    passkey = user.passkeys.create!(
      external_id: credential.id,
      public_key: credential.public_key,
      sign_count: credential.sign_count,
      nickname: Passkey.nickname_from(request.user_agent)
    )
    sign_in(user, passkey: passkey)
    redirect_to root_path, notice: "You are set up. This device can open Diaberry now."
  rescue WebAuthn::Error, ActiveRecord::RecordInvalid => e
    Rails.logger.warn("Account claim refused: #{e.class}")
    refuse("That passkey could not be added.")
  end

  private

  def user = User.sole_user

  # The door closes the moment there is a credential to guard.
  def require_unclaimed_account
    head :forbidden unless Account.unclaimed?
  end

  def refuse(message)
    redirect_to new_session_path, alert: message
  end
end
