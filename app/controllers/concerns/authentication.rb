# The routing gate (SPEC §6.1): no account -> onboarding, account but no
# session -> the passkey sign-in screen, and onboarding disappears once an
# account exists.
module Authentication
  extend ActiveSupport::Concern

  SESSION_MAX_AGE = 30.days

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
    Current.user = authenticated_user
  end

  def authenticated_user
    return nil if session[:user_id].blank?

    since = authenticated_since
    return nil if since.nil? || since < SESSION_MAX_AGE.ago

    user = User.find_by(id: session[:user_id])
    return nil if user.nil? || revoked?(user, since)
    user
  end

  def authenticated_since
    Time.zone.parse(session[:authenticated_at].to_s)
  rescue ArgumentError, TypeError
    nil
  end

  # An encrypted cookie cannot be cancelled one device at a time, so removing a
  # passkey moves a line on the user instead: every session that authenticated
  # before it is refused from the next request onwards (SPEC §6.1).
  def revoked?(user, since)
    user.sessions_valid_from.present? && since < user.sessions_valid_from
  end

  def require_account
    redirect_to onboarding_path unless User.exists?
  end

  def require_session
    return if Current.user
    reset_session
    redirect_to new_session_path
  end

  def sign_in(user)
    reset_session
    session[:user_id] = user.id
    session[:authenticated_at] = Time.current.iso8601(6)
    Current.user = user
  end

  def sign_out
    reset_session
    Current.user = nil
  end

  # Cuts every session but the one making the request — which has just proved
  # itself, and is the device in the owner's hand. The surviving session is
  # stamped with the value the database actually kept, so it can never land a
  # rounded microsecond on the wrong side of its own cutoff.
  def revoke_other_sessions!(user)
    user.update!(sessions_valid_from: Time.current)
    session[:authenticated_at] = user.sessions_valid_from.iso8601(6)
  end

  def signed_in? = Current.user.present?
end
