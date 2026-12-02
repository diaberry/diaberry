class SessionsController < ApplicationController
  include WebauthnCeremony

  layout "plain"

  allow_without_session

  rate_limit to: 10, within: 1.minute, only: [ :options, :create ],
             with: -> { render_rate_limited }

  def new
    redirect_to onboarding_path and return if User.none?
    redirect_to root_path and return if signed_in?

    # An account with no passkey has nothing to sign in with, so offer to
    # register the first one rather than leaving the app unreachable.
    @unclaimed = claimable?
  end

  # Discoverable credentials, so the sign-in screen needs no username field:
  # one button, "Sign in with your passkey" (SPEC §6.1).
  def options
    render json: request_options
  end

  def create
    assertion = submitted_assertion
    challenge = stashed_challenge
    return reject("That sign-in did not complete. Try again.") if assertion.nil? || challenge.blank?

    passkey = Passkey.find_by(external_id: assertion.id)
    return reject("That passkey is not registered here.") if passkey.nil?

    assertion.verify(challenge, public_key: passkey.public_key, sign_count: passkey.sign_count,
                     user_verification: true)
    passkey.update!(sign_count: assertion.sign_count, last_used_at: Time.current)
    sign_in(passkey.user, passkey: passkey)
    redirect_to root_path
  rescue WebAuthn::OriginVerificationError
    Rails.logger.warn("Passkey sign-in refused: origin does not match APP_ORIGIN")
    reject(Onboarding::Completion::WRONG_ADDRESS)
  rescue WebAuthn::Error => e
    Rails.logger.warn("Passkey sign-in refused: #{e.class}")
    reject("That passkey could not be verified.")
  end

  def destroy
    sign_out
    redirect_to new_session_path
  end

  private

  def reject(message)
    flash.now[:alert] = message
    @unclaimed = claimable?
    render :new, status: :unprocessable_entity
  end

  def render_rate_limited
    flash.now[:alert] = "Too many tries. Wait a minute and try again."
    @unclaimed = claimable?
    render :new, status: :too_many_requests
  end

  # Offering a button that ClaimsController would refuse helps nobody: on a
  # gated deployment the first passkey needs a setup link too (SPEC §6.1).
  def claimable? = Account.unclaimed? && setup_authorized?
end
