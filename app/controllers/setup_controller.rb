# The way in on a gated deployment. The server log prints the URL on every
# boot while the app is unclaimed, and `bin/rails diaberry:setup_link` prints
# the same link over SSH; opening it unlocks the wizard — or the claim flow,
# if a user row already exists without a passkey — for half an hour
# (SPEC §6.1).
#
# The link stays valid until the account is claimed, and is deliberately not
# single-use, unlike the recovery link: it opens a door onto an empty app,
# and the first browser to finish is the only one that can, because the
# account can only be created once. Once a passkey exists every setup link
# is dead, and an old one in scrollback just points at the sign-in screen.
class SetupController < ApplicationController
  layout "plain"

  allow_without_account

  rate_limit to: 10, within: 1.minute, with: -> { head :too_many_requests }

  def show
    return redirect_to new_session_path if Passkey.exists?
    return render_refused unless SetupLink.valid?(params[:token])

    allow_setup!
    redirect_to User.none? ? onboarding_path : new_session_path
  end

  private

  def render_refused
    flash.now[:alert] = "That setup link isn't valid. The server log prints a good one on every boot."
    render template: "setup/closed", status: :unprocessable_entity
  end
end
