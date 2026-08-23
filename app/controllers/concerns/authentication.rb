# The routing gate (SPEC §6.1): no account -> onboarding, account but no
# session -> the passkey sign-in screen, and onboarding disappears once an
# account exists.
#
# A session is a `Device` row plus a token in the cookie. The row is what
# decides: it can be listed in Profile, and deleted from another device, which
# is what a session made only of cookie could never be. `session` below is
# always the cookie; `Current.device` is always the row.
module Authentication
  extend ActiveSupport::Concern

  TOKEN_KEY = :device_token

  included do
    before_action :load_current_user
    before_action :require_account
    before_action :require_session
  end

  class_methods do
    def allow_without_account(**options)
      skip_before_action :require_account, **options
      skip_before_action :require_session, **options
    end

    def allow_without_session(**options)
      skip_before_action :require_session, **options
    end
  end

  private

  def load_current_user
    Current.device = authenticated_device
    Current.user = Current.device&.user
  end

  # The row is the gate, so a cookie that outlived its thirty days buys nothing,
  # and one whose row has been deleted from another device stops working on this
  # request rather than at some expiry.
  def authenticated_device
    token = session[TOKEN_KEY].presence
    return nil if token.nil?

    device = Device.find_by(token: token)
    return nil if device.nil?

    if device.expired?
      device.destroy
      return nil
    end

    device.seen!
    device
  end

  def require_account
    redirect_to onboarding_path unless User.exists?
  end

  def require_session
    return if Current.user
    reset_session
    redirect_to new_session_path
  end

  # Every way in comes through here: the passkey ceremony, the claim of an
  # unclaimed account, and the recovery link (which has no passkey to name).
  def sign_in(user, passkey: nil)
    reset_session
    device = Device.open!(user: user, request: request, passkey: passkey)
    session[TOKEN_KEY] = device.token
    Current.device = device
    Current.user = user
  end

  def sign_out
    Current.device&.destroy
    reset_session
    Current.device = nil
    Current.user = nil
  end

  # Everything but the device in your hand, which has just proved itself.
  def revoke_other_devices!(user)
    user.devices.where.not(id: Current.device&.id).destroy_all
  end

  def signed_in? = Current.user.present?
end
