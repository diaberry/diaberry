# The one password an AID uploads with (SPEC §6.6).
#
# Both actions redirect with the plaintext in the flash rather than in the
# query string: it is a password, and a query string is written to the browser
# history, the referrer and any proxy's access log. The flash is read once by
# the panel, which is the only place it is ever rendered.
class UploadCredentialController < ApplicationController
  # Rotating is destructive - uploads stop until the new one is pasted in - so
  # a stuck finger cannot walk through a dozen passwords.
  # In the panel, like everything else this controller answers: the section is
  # a frame, and a frame render discards a page-level flash (§8.8.4).
  rate_limit to: 5, within: 1.minute, only: :update,
             with: -> {
               redirect_to profile_path(manage: 1),
                           flash: { source_note: "Give it a minute." }
             }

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

  # `self` rides along so a rotation asked for by the other-device panel comes
  # back with that panel open, and the plaintext goes into the code (§8.8.4).
  def reveal(password)
    redirect_to profile_path(manage: 1, self: params[:self].presence_in(%w[qr link])),
                flash: { upload_password: password }
  end
end
