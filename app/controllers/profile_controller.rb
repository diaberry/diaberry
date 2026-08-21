class ProfileController < ApplicationController
  def show
    @connection ||= Current.user.nightscout_connection || Current.user.build_nightscout_connection
    @backfill = Nightscout::Backfill.progress
  end
end
