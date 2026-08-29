# Switching between reading someone else's Nightscout and being the endpoint an
# AID uploads to (SPEC §5.9). Both directions are one tap and neither loses
# anything: the Nightscout row, the upload credential and the readings already
# imported all stay where they are.
class SourceModeController < ApplicationController
  def update
    mode = params[:source_mode]
    return redirect_to profile_path(manage: 1) unless User::SOURCE_MODES.include?(mode)

    password = nil
    if mode == "default" && !UploadCredential.exists?
      _credential, password = UploadCredential.mint!(claimed: true)
    end
    Current.user.update!(source_mode: mode)

    redirect_to profile_path(manage: 1), flash: { upload_password: password }.compact
  end
end
