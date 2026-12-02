# Switching between reading someone else's Nightscout and being the endpoint an
# AID uploads to (SPEC §5.9). One tap either way, and nothing is lost by
# changing your mind.
class SourceModeController < ApplicationController
  include FreshPasskey

  # Going to Default when there is no password yet makes the first one and shows
  # it, which is a new way to read the whole archive: the device in your hand,
  # as for any new password (UploadCredentialController). Going to Default with
  # one already there mints nothing, and going back to Sidecar never does.
  before_action :require_fresh_passkey, only: :update, if: :minting_the_first_password?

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

  private

  def minting_the_first_password?
    params[:source_mode] == "default" && !UploadCredential.exists?
  end

  # In the panel, where the button was pressed.
  def refuse_without_passkey
    redirect_to profile_path(manage: 1), flash: { source_note: passkey_refusal }
  end
end
