# The routing gate (PLAN §6.1): no account -> onboarding, account but no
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
    return nil if session_expired?
    User.find_by(id: session[:user_id])
  end

  def session_expired?
    authenticated_at = session[:authenticated_at]
    return true if authenticated_at.blank?
    Time.zone.parse(authenticated_at.to_s) < SESSION_MAX_AGE.ago
  rescue ArgumentError, TypeError
    true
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
    session[:authenticated_at] = Time.current.iso8601
    Current.user = user
  end

  def sign_out
    reset_session
    Current.user = nil
  end

  def signed_in? = Current.user.present?
end
