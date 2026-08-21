class NightscoutConnectionController < ApplicationController
  # "Check again" on the empty diary, and "Refresh now" in Profile. Both only
  # ever enqueue work; the status dot reports what happened (PLAN §8.8).
  def refresh
    connection = Current.user.nightscout_connection
    if connection.nil?
      redirect_back fallback_location: profile_path, alert: "There is no Nightscout site to check yet."
      return
    end

    if connection.empty_source? || connection.status != "ok"
      BackfillJob.perform_later
    else
      SyncNightscoutJob.perform_later
    end

    redirect_back fallback_location: diary_path, notice: "Looking for new readings now."
  end
end
