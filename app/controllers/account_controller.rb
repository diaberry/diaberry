# Deleting the account. There is one way to do it and it cannot be undone, so
# the word has to be typed out (SPEC §8.8.9).
class AccountController < ApplicationController
  include FreshPasskey

  # The word typed out says you meant it; the passkey says it is you
  # (SPEC §6.1).
  before_action :require_fresh_passkey

  CONFIRMATION = "DELETE".freeze

  def destroy
    return refuse("Type DELETE to confirm.") unless params[:confirm].to_s.strip == CONFIRMATION

    Account.erase!
    reset_session
    # You were signed in a moment ago, which is proof enough to walk the wizard
    # again — no SSH round trip to start over (SPEC §6.1).
    allow_setup!
    redirect_to onboarding_path, notice: "Everything is gone. Diaberry is empty again."
  end

  private

  def refuse_without_passkey = refuse(passkey_refusal)

  # Said in the dialog, which comes back open with the sentence in it: the button
  # that was pressed is inside it, and a banner at the top of the page would be a
  # long scroll from there. The anchor keeps the page under it at the danger
  # zone, so closing the dialog leaves you where you were (SPEC §8.8 item 9).
  def refuse(message)
    redirect_to profile_path(anchor: "danger"), flash: { danger_error: message }
  end
end
