# Onboarding and the claim flow are the two doors that open without a passkey,
# and until an account exists both stand open to whoever asks. On a public
# address that is a race: between the deploy finishing and the six questions
# being answered, the first stranger to arrive owns the account — and the
# hostname is not a secret, because Let's Encrypt publishes every certificate
# it signs to the public Certificate Transparency logs, which are scanned
# continuously (SPEC §6.1).
#
# So on a gated deployment both doors stay shut until someone with SSH mints a
# setup link. Development and test are never gated: the wizard is the app's
# front door while you are building it.
#
# The helpers live here for every controller; the gate itself is declared by
# the two controllers that need it, so the surfaces reachable without a
# passkey stay explicit and easy to audit.
module SetupAuthorization
  extend ActiveSupport::Concern

  SESSION_KEY = "setup_allowed_until".freeze

  # A different verifier purpose from :passkey_recovery, so neither link can
  # ever be spent as the other.
  TOKEN_PURPOSE = :onboarding_setup

  # The link is good for fifteen minutes; the window it opens lasts long enough
  # to read six questions without hurrying.
  TOKEN_MAX_AGE = 15.minutes
  WINDOW = 30.minutes

  private

  def require_setup_authorization
    return if setup_authorized?

    # HEAD is routed like GET, so it has to be named alongside it; everything
    # else is a form post that only needs the refusal.
    if request.get? || request.head?
      render template: "setup/closed", layout: "plain", status: :forbidden
    else
      head :forbidden
    end
  end

  def setup_authorized?
    return true unless Diaberry.gated_setup
    # Already inside. There is nothing left for this gate to guard.
    return true if Current.user

    setup_window_open?
  end

  def setup_window_open?
    deadline = session[SESSION_KEY]
    deadline.present? && Time.zone.parse(deadline.to_s) > Time.current
  rescue ArgumentError, TypeError
    false
  end

  # Opened by a valid setup link, and by deleting the account: you were signed
  # in a moment before, which is all the proof this needs.
  def allow_setup!
    session[SESSION_KEY] = WINDOW.from_now.iso8601
  end
end
