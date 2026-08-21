# The one way back in when every passkey is gone. The link is printed by
# `bin/rails diaberry:recovery` on the server, is good for fifteen minutes, and
# lands on the profile page so a new passkey can be registered (PLAN §6.1).
class RecoveriesController < ApplicationController
  allow_without_session

  rate_limit to: 10, within: 1.minute, with: -> { head :too_many_requests }

  def show
    payload = Rails.application.message_verifier(:passkey_recovery).verified(params[:token])
    user = payload && User.find_by(id: payload["user_id"] || payload[:user_id])

    if user
      sign_in(user)
      redirect_to profile_path, notice: "You are in. Add a passkey now, before you close this."
    else
      redirect_to new_session_path, alert: "That link has expired. Run the recovery task again."
    end
  end
end
