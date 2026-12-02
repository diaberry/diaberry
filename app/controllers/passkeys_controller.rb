class PasskeysController < ApplicationController
  include WebauthnCeremony

  # Onboarding registers the very first passkey before an account exists; every
  # other registration happens from inside a session.
  allow_without_account only: :options
  before_action :require_registration_context, only: :options

  rate_limit to: 10, within: 1.minute, only: [ :options, :proof_options, :create ],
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

  # The assertion a registration has to be vouched for with: the sign-in's own
  # ceremony, in a challenge slot of its own so the registration's, asked for a
  # moment later, does not overwrite it (SPEC §6.1).
  def proof_options
    render json: request_options(key: PROOF_KEY)
  end

  # A passkey is a way in, and one added from a signed-in device survives
  # revoking every device and removing the old passkeys: it would pass every
  # other check here as well. So it is registered with a passkey already here
  # vouching for it, in the same request, unless the device was opened by a
  # recovery link and has none that works (Device#recovering?).
  def create
    return refuse_adding unless may_add_a_passkey?

    credential = submitted_credential
    challenge = stashed_challenge
    return redirect_back_with("That did not complete. Try again.") if credential.nil? || challenge.blank?

    credential.verify(challenge, user_verification: true)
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

  def may_add_a_passkey?
    Current.device&.recovering? || proved_by_passkey?(from: :proof, challenge_key: PROOF_KEY)
  end

  # A device with no passkey behind it that is no longer within the recovery
  # window has nothing to vouch with and is told what to do, rather than "use
  # your passkey" when the one it had is on a phone that was lost.
  def refuse_adding
    ran_out = Current.device&.passkey_id.nil? && !@unknown_passkey
    redirect_to profile_path, alert: ran_out ? RECOVERY_RAN_OUT : passkey_refusal
  end

  RECOVERY_RAN_OUT = "That needs your passkey, and a sign-in from a recovery link only lasts half an hour. " \
                     "Run the recovery task again and add the new passkey straight away."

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
