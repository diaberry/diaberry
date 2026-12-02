# One signed-in device: the server's half of a session. The cookie carries the
# token and nothing else, so a session can be listed, named, and cancelled on
# its own — which is what "sign my stolen Mac out from my phone" needs
# (SPEC §6.1).
#
# `session` in a controller is still the cookie. This is the row.
class Device < ApplicationRecord
  belongs_to :user
  belongs_to :passkey, optional: true

  # The address and the agent are personal, and nothing is ever looked up by
  # either, so both are encrypted (SPEC §6.3).
  encrypts :ip_address
  encrypts :user_agent

  has_secure_token :token

  # A sign-in is worth thirty days, wherever the cookie says it expires — the
  # cookie is a ticket, this is the gate (SPEC §6.1).
  MAX_AGE = Diaberry::SESSION_MAX_AGE

  # A write per request would be a write per page view. Five minutes is close
  # enough for "Active 2 hours ago" and turns a busy afternoon into a handful
  # of updates.
  SEEN_EVERY = 5.minutes

  # Anything under this reads as now rather than as a number of minutes.
  ACTIVE_NOW = 2.minutes

  # The names `DeviceName` gives a device you carry. One of these having signed
  # in is what answers "Add Diaberry to your phone" (SPEC §7.5): the app is
  # plainly on a phone, because a phone asked for a page.
  POCKET = [ "iPhone", "iPad", "Android phone" ].freeze

  validates :name, presence: true

  scope :recent, -> { order(last_seen_at: :desc) }
  scope :pocket, -> { where(name: POCKET) }
  scope :expired, -> { where(authenticated_at: ...MAX_AGE.ago) }

  # Everything the row knows about the request that opened it. Kept in one
  # place because two controllers sign in (a passkey, and a recovery link).
  def self.open!(user:, request:, passkey: nil)
    agent = request.user_agent
    create!(
      user: user, passkey: passkey,
      name: DeviceName.device(agent), browser: DeviceName.browser(agent),
      ip_address: request.remote_ip, user_agent: agent,
      authenticated_at: Time.current, last_seen_at: Time.current
    )
  end

  def expired? = authenticated_at < MAX_AGE.ago

  # How long after a recovery link opens a device it may add a passkey with
  # nothing to prove.
  RECOVERY_WINDOW = 30.minutes

  # A recovery link opens a device with no passkey behind it (SPEC §3.2), and
  # the person on it may have none that works: the old one was on the phone that
  # was lost. So for a little while it can register a new one without proving
  # itself with one it has. The link was minted over SSH, which is the stronger
  # proof, and it is spent on use. The window is what keeps a device whose
  # passkey was removed long ago, or a cookie that outlived the sitting, from
  # being one (SPEC §6.1).
  def recovering? = passkey_id.nil? && authenticated_at > RECOVERY_WINDOW.ago

  # Only when it would say something new.
  def seen!
    return if last_seen_at > SEEN_EVERY.ago
    update_column(:last_seen_at, Time.current)
  end

  def active_now? = last_seen_at > ACTIVE_NOW.ago
end
