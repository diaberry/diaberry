# Signing a device out from another one. Deleting the row is the whole of it:
# the cookie on that device still exists and still decrypts, but the gate it
# names is gone, so its next request is refused (SPEC §6.1).
class DevicesController < ApplicationController
  # The device making the request cannot revoke itself here — that is "Log out",
  # which belongs to SessionsController and clears its own cookie too. Left
  # available it would leave a signed-in browser holding a token to nothing.
  def destroy
    device = Current.user.devices.find(params[:id])
    return redirect_to profile_path, alert: "That is this device. Use Log out." if current?(device)

    device.destroy
    redirect_to profile_path, notice: "#{device.name} is signed out."
  end

  # The panic button: everything but the device in your hand.
  def destroy_others
    signed_out = Current.user.devices.where.not(id: Current.device&.id).count
    revoke_other_devices!(Current.user)
    redirect_to profile_path,
                notice: signed_out.zero? ? "This is your only device." :
                        "#{helpers.pluralize(signed_out, 'other device')} signed out."
  end

  private

  def current?(device) = device.id == Current.device&.id
end
