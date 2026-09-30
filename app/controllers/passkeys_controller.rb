class PasskeysController < ApplicationController
  include WebauthnCeremony

  # Onboarding registers the very first passkey before an account exists; every
  # other registration happens from inside a session.
  allow_without_account only: :options
  before_action :require_registration_context, only: :options

  rate_limit to: 10, within: 1.minute, only: [ :options, :create ],
             with: -> { head :too_many_requests }

  # Removing a way in needs the device in your hand: it is the one action here
  # that can leave the owner outside and someone else inside (SPEC §6.1). Asked
  # for inside the action rather than as a before_action, so that the refusal
  # that has nothing to do with identity — this is your only passkey — does not
  # ask for a fingerprint first.
  include FreshPasskey

  def options
    if Current.user
      render json: creation_options(handle: Current.user.webauthn_id, name: Current.user.name,
                                    exclude: Current.user.passkeys.pluck(:external_id))
    else
      render json: creation_options(handle: onboarding_state.webauthn_id,
                                    name: onboarding_state.name.presence || "Diaberry")
    end
  end

  def create
    credential = submitted_credential
    challenge = stashed_challenge
    return redirect_back_with("That did not complete. Try again.") if credential.nil? || challenge.blank?

    credential.verify(challenge)
    Current.user.passkeys.create!(
      external_id: credential.id,
      public_key: credential.public_key,
      sign_count: credential.sign_count,
      nickname: Passkey.nickname_from(request.user_agent)
    )
    redirect_to profile_path, notice: "That device can open Diaberry now."
  rescue WebAuthn::Error, ActiveRecord::RecordInvalid => e
    Rails.logger.warn("Passkey registration refused: #{e.class}")
    redirect_back_with("That passkey could not be added.")
  end

  def update
    passkey.update(nickname: params.expect(passkey: [ :nickname ])[:nickname])
    redirect_to profile_path
  end

  # Never leave the account with no way in.
  def destroy
    if Current.user.passkeys.count <= 1
      refuse_removal("This is your only passkey. Add another one first.")
    elsif !proved_by_passkey?
      refuse_removal(passkey_refusal)
    else
      # Removing a passkey ends the sessions it opened — that is the association's
      # `dependent: :destroy` doing it, so it is exact rather than "everything
      # else". The device in your hand is detached first: it has just proved
      # itself, and bouncing it would be theatre (SPEC §6.1).
      Current.device&.update!(passkey: nil) if Current.device&.passkey_id == passkey.id
      signed_out = passkey.devices.count
      passkey.destroy!
      redirect_to profile_path, notice: destroyed_notice(signed_out)
    end
  end

  private

  def destroyed_notice(signed_out)
    return "That passkey is gone." if signed_out.zero?
    "That passkey is gone, and #{helpers.pluralize(signed_out, 'device')} signed in with it."
  end

  def passkey = Current.user.passkeys.find(params[:id])

  def onboarding_state = Onboarding::State.load(session)

  def require_registration_context
    return if Current.user
    return if User.none? && onboarding_state.ready_to_create?
    head :forbidden
  end

  # Said under the row whose cross was pressed, not in a banner at the top of a
  # page that has just reloaded: back to the section, with the sentence and the
  # id of the row it belongs to (SPEC §8.8 item 5).
  def refuse_removal(message)
    redirect_to profile_path(anchor: "passkeys"),
                flash: { passkey_error: message, passkey_error_for: passkey.id }
  end

  def redirect_back_with(message)
    redirect_to(Current.user ? profile_path : onboarding_path(step: "done"), alert: message)
  end
end
