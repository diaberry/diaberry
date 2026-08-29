# Switching between reading someone else's Nightscout and being the endpoint an
# AID uploads to (SPEC §5.9). One tap either way, and nothing is lost by
# changing your mind.
class SourceModeController < ApplicationController
  def update
    mode = params[:source_mode]
    return redirect_to profile_path(manage: 1) unless User::SOURCE_MODES.include?(mode)

    password = if mode == "default"
      Beacon::ModeSwitch.to_default!(Current.user)
    else
      Beacon::ModeSwitch.to_sidecar!(Current.user) and nil
    end

    redirect_to profile_path(manage: 1), flash: { upload_password: password }.compact
  end

  # Ending the overlap early, once you are sure nothing else uploads to
  # Nightscout any more.
  def stop_reading
    Beacon::ModeSwitch.stop_reading!(Current.user)
    redirect_to profile_path(manage: 1)
  end
end
