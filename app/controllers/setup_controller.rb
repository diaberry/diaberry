# The way in on a gated deployment. `bin/rails diaberry:setup_link` prints the
# URL over SSH; opening it unlocks the wizard — or the claim flow, if a user row
# already exists without a passkey — for half an hour (SPEC §6.1).
#
# Deliberately not single-use, unlike the recovery link: this one opens a door
# onto an empty app, and the first browser to finish is the only one that can,
# because the account can only be created once.
class SetupController < ApplicationController
  layout "plain"

  allow_without_account

  rate_limit to: 10, within: 1.minute, with: -> { head :too_many_requests }

  def show
    return render_expired unless valid_token?

    allow_setup!
    redirect_to User.none? ? onboarding_path : new_session_path
  end

  private

  def valid_token?
    Rails.application.message_verifier(SetupAuthorization::TOKEN_PURPOSE)
         .verified(params[:token]).present?
  end

  def render_expired
    flash.now[:alert] = "That setup link has expired. Run the task again on the server."
    render template: "setup/closed", status: :unprocessable_entity
  end
end
