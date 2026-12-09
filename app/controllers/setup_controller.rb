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

  # A phone is shown "use a computer" in place of the box, so a code posted from
  # one is refused the way the wizard refuses its answers (SPEC §8.1).
  before_action -> { head :forbidden if phone_waits_for_a_computer? }, only: :create

  def show
    return redirect_to new_session_path if Passkey.exists?
    return render_refused unless SetupLink.valid?(params[:token])

    allow_setup!
    redirect_to User.none? ? onboarding_path : new_session_path
  end

  # The same door, opened with a code pasted into the box on the closed page
  # instead of a link (Diaberry.setup_code, SPEC §6.1). Nothing is said about
  # whether a code exists: without one this is a 404, as if the route were not
  # there. The code is compared as two digests, so neither its length nor where
  # a guess goes wrong shows in how long the answer takes, and the ten-a-minute
  # limit above is the only brake a guesser meets.
  def create
    return head :not_found unless Diaberry.setup_code
    return redirect_to new_session_path if Passkey.exists?

    unless code_matches?(params[:code])
      flash.now[:alert] = "That code isn't right. Try copying it again."
      return render template: "setup/closed", status: :unprocessable_entity
    end

    allow_setup!
    redirect_to User.none? ? onboarding_path : new_session_path
  end

  private

  def code_matches?(given)
    ActiveSupport::SecurityUtils.secure_compare(
      Digest::SHA256.hexdigest(given.to_s.strip),
      Digest::SHA256.hexdigest(Diaberry.setup_code)
    )
  end

  def render_refused
    flash.now[:alert] = "That setup link isn't valid. The server log prints a good one on every boot."
    render template: "setup/closed", status: :unprocessable_entity
  end
end
