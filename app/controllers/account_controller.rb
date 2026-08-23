# Deleting the account. There is one way to do it and it cannot be undone, so
# the word has to be typed out (SPEC §8.8.9).
class AccountController < ApplicationController
  include FreshPasskey

  # The word typed out says you meant it; the passkey says it is you
  # (SPEC §6.1).
  before_action :require_fresh_passkey

  CONFIRMATION = "DELETE".freeze

  def destroy
    unless params[:confirm].to_s.strip == CONFIRMATION
      redirect_to profile_path, alert: "Type DELETE to confirm."
      return
    end

    Account.erase!
    reset_session
    # You were signed in a moment ago, which is proof enough to walk the wizard
    # again — no SSH round trip to start over (SPEC §6.1).
    allow_setup!
    redirect_to onboarding_path, notice: "Everything is gone. Diaberry is empty again."
  end
end
