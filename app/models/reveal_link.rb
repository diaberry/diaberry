# An invite, or a link that sets up one of your own devices (SPEC §3.16).
#
# One model for three kinds, because the rule is identical for all of them and
# it is a rule worth writing once:
#
# - **Loading the page does not spend the link.** WhatsApp, iMessage and Slack
#   fetch a URL to build a preview, so a bare GET must never count as opened.
#   The reveal is a deliberate tap.
# - **Revealing binds it to that browser, it does not destroy it.** She taps,
#   goes to the App Store, installs the app, comes back - and the details are
#   still there. Fifteen minutes, same browser. Any other browser is told it
#   has already been used.
# - **Done is a one-way door.** No "show me those details again": a lost link
#   means a new invite from the owner, not a way back into an old one.
class RevealLink < ApplicationRecord
  KINDS = %w[invite share_setup upload_setup].freeze

  # Seven days to open it at all, then fifteen minutes from the tap.
  OPEN_FOR = 7.days
  GRACE = 15.minutes

  PATHS = { "invite" => "i", "share_setup" => "d", "upload_setup" => "s" }.freeze

  belongs_to :share, optional: true

  encrypts :secret
  # The plaintext beside its digest, so the panel can print the URL on a GET
  # every time it is opened - the same trade `shares.token` already makes.
  encrypts :token

  validates :kind, inclusion: { in: KINDS }

  scope :unrevealed, -> { where(revealed_at: nil) }

  class << self
    # Returns `[link, token]`: the plaintext exists only here, and the caller
    # renders the URL from it before it is gone.
    def mint!(kind:, share: nil, secret: nil, app_label: nil)
      token = Beacon::Secret.token
      link = create!(kind: kind, share: share, secret: secret, app_label: app_label,
                     token: token, token_digest: Beacon::Secret.digest(token),
                     expires_at: OPEN_FOR.from_now)
      [ link, token ]
    end

    def find_by_token(token)
      return nil if token.blank?

      link = find_by(token_digest: Beacon::Secret.digest(token))
      return nil if link.nil?

      link if ActiveSupport::SecurityUtils.secure_compare(link.token_digest,
                                                          Beacon::Secret.digest(token))
    end
  end

  def revealed? = revealed_at.present?

  def expired?
    return expires_at < Time.current if revealed_at.nil?

    revealed_at + GRACE < Time.current
  end

  def reveal!(browser_key)
    update!(revealed_at: Time.current, browser_key_digest: Beacon::Secret.digest(browser_key.to_s))
  end

  def bound_to?(browser_key)
    return false if browser_key_digest.blank? || browser_key.blank?

    ActiveSupport::SecurityUtils.secure_compare(browser_key_digest,
                                                Beacon::Secret.digest(browser_key.to_s))
  end

  # What the page should show, which is the whole of the rule in one method.
  def page_state(browser_key)
    return :ran_out if expired?
    return :intro unless revealed?

    bound_to?(browser_key) ? :ready : :used
  end

  def address = upload_setup? ? UploadCredential.address : share&.address

  def password = upload_setup? ? secret : share&.token

  def upload_setup? = kind == "upload_setup"

  def url(plaintext = token) = "#{Diaberry.origin}/#{PATHS.fetch(kind)}/#{plaintext}"
end
