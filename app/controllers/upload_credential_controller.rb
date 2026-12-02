# The one password an AID uploads with (SPEC §6.6).
#
# Both actions redirect with the plaintext in the flash rather than in the
# query string: it is a password, and a query string is written to the browser
# history, the referrer and any proxy's access log. The flash is read once by
# the panel, which is the only place it is ever rendered.
#
# Both ask for the device in your hand first. A new password is a new way to
# read the whole archive, from anywhere, and it outlives the session that asked
# for it: signing that device out afterwards takes nothing back, which is what
# the export's own step-up is for (SPEC §6.1). The mode switch, which mints the
# first one, asks the same.
class UploadCredentialController < ApplicationController
  include FreshPasskey

  # Rotating is destructive - uploads stop until the new one is pasted in - so
  # a stuck finger cannot walk through a dozen passwords.
  # In the panel, like everything else this controller answers: the section is
  # a frame, and a frame render discards a page-level flash (§8.8.4).
  rate_limit to: 5, within: 1.minute, only: :update,
             with: -> {
               redirect_to profile_path(manage: 1),
                           flash: { source_note: "Give it a minute." }
             }

  before_action :require_fresh_passkey

  # Called when a mode switch finds no credential, not by a button.
  def create
    return redirect_to profile_path(manage: 1) if UploadCredential.exists?

    _credential, password = UploadCredential.mint!(claimed: true)
    reveal(password)
  end

  def update
    credential = UploadCredential.first
    return redirect_to profile_path(manage: 1) if credential.nil?

    reveal(credential.rotate!)
  end

  private

  # Said in the panel, where the button was pressed: the section is a frame, and
  # a frame render discards a page-level flash (§8.8.4).
  def refuse_without_passkey
    redirect_to panel_path, flash: { source_note: passkey_refusal }
  end

  def panel_path = profile_path(manage: 1, self: params[:self].presence_in(%w[qr link]))

  # `self` rides along so a rotation asked for by the other-device panel comes
  # back with that panel open, and the plaintext goes into the code (§8.8.4).
  def reveal(password)
    redirect_to panel_path, flash: { upload_password: password }
  end
end
