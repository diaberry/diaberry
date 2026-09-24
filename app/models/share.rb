# One person or one device that can read your glucose (SPEC §3.15).
#
# The address *is* the credential: `/b/<token>` is both where the data lives
# and the permission to read it. That is the trade the README states plainly -
# a share link is like a house key - and it is what makes a follower app need
# nothing but one string.
#
# **State is derived, never stored.** A row does not get "turned off" by a
# nightly job that could fail quietly; what it is now is worked out from three
# timestamps every time it is asked, and the read door asks at request time.
class Share < ApplicationRecord
  KINDS = %w[person device].freeze
  ICONS = %w[display phone watch tablet].freeze

  # Nothing fetched for a month and the link stops working. An address left
  # alive on a forgotten screen is the risk; the silence is not.
  DORMANT_AFTER = 30.days

  # A device that never connected was probably set up wrong or never set up at
  # all, and its address should not outlive the attempt.
  UNFETCHED_LIFETIME = 7.days

  # A follower app polls every minute. That should cost one write, not one per
  # request (the `Device#seen!` pattern).
  SEEN_EVERY = 1.minute

  encrypts :name
  encrypts :token

  has_one_attached :photo
  has_one :invite, -> { where(kind: "invite") }, class_name: "RevealLink", dependent: :destroy,
          inverse_of: :share
  has_many :reveal_links, dependent: :destroy

  validates :name, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :icon, inclusion: { in: ICONS }, allow_nil: true
  validate :photo_is_a_reasonable_image

  scope :newest_first, -> { order(created_at: :desc) }

  class << self
    # Returns `[share, token]`. The token is the address, so it is shown once
    # on the panel that created it and printed from the row after that.
    def mint!(name:, kind:, icon: nil)
      token = Beacon::Secret.token
      share = create!(name: name, kind: kind, icon: icon, token: token,
                      token_digest: Beacon::Secret.digest(token))
      RevealLink.mint!(kind: "invite", share: share) if share.person?
      [ share.reload, token ]
    end

    # Digest lookup, constant-time compare, and then the question the digest
    # cannot answer: is this share still one we serve?
    def authenticate(token)
      return nil if token.blank?

      share = find_by(token_digest: Beacon::Secret.digest(token))
      return nil if share.nil?
      return nil unless ActiveSupport::SecurityUtils.secure_compare(share.token_digest,
                                                                    Beacon::Secret.digest(token))

      share if share.servable?
    end
  end

  def person? = kind == "person"
  def device? = kind == "device"

  def never_fetched? = first_fetched_at.nil?

  def dormant? = last_fetched_at.present? && last_fetched_at < DORMANT_AFTER.ago

  # Refused at request time rather than swept: a sweep that failed would leave
  # a live address behind, and this cannot.
  def servable?
    return false if dormant?
    return false if device? && never_fetched? && created_at < UNFETCHED_LIFETIME.ago

    true
  end

  # A person's row follows the invite: seven days to open it, and once opened,
  # the fifteen minutes it stays readable (`RevealLink#expired?`). It used to
  # read only `expires_at`, so an invite that had been tapped and had run its
  # grace out still sat at "not opened yet · expires in 6 days" while the page
  # it pointed to said it had run out (a user report, 2026-09-10).
  def state
    return :dormant if dormant?
    return :live if first_fetched_at.present?
    return invite.present? && !invite.expired? ? :waiting : :expired if person?

    waiting_or_expired(created_at + UNFETCHED_LIFETIME)
  end

  # The three groups the list is drawn in: what works, what still needs doing,
  # and what has stopped.
  def group
    case state
    when :live then :live
    when :dormant then :dormant
    else :todo
    end
  end

  # What we can honestly say. We never know *who* is fetching - the address
  # authenticates itself, and a forwarded link is invisible - nor whether a
  # human looked, since apps poll on a timer. So every line here is about the
  # log, not about the person.
  def detail
    case state
    when :live then "Since #{on(first_fetched_at)}"
    when :dormant then "Nothing since #{on(last_fetched_at)} · turned off"
    when :waiting then waiting_detail
    else expired_detail
    end
  end

  def action_label
    return "Make a new invite" if reinvite?

    case state
    when :waiting then person? ? "Send the invite again" : "See the address again"
    end
  end

  # An invite that has been opened is bound to the browser that opened it, so
  # sending the same link again would hand over a page that says "already
  # opened". The only useful offer from then on is a fresh one.
  def reinvite?
    return false unless person?

    state == :expired || invite&.revealed? || false
  end

  # A row that still works asks before it goes; one that has already stopped
  # working has nothing left to lose.
  def confirm_removal? = %i[live waiting].include?(state)

  def remove_title = "Remove #{name}"

  def address = "#{Diaberry.origin}/b/#{token}"

  # The design prints it without the scheme, which is what a person reads out.
  def display_address = address.sub(%r{\Ahttps?://}, "")

  def password = token

  # The same row back to waiting with a new link, rather than a new row: the
  # person is the same person, and their history of trying is not interesting.
  def reinvite!
    invite&.destroy
    reload
    RevealLink.mint!(kind: "invite", share: self).last
  end

  def fetched!
    return if last_fetched_at.present? && last_fetched_at > SEEN_EVERY.ago

    update_columns(first_fetched_at: first_fetched_at || Time.current,
                   last_fetched_at: Time.current)
  end

  private

  def waiting_or_expired(deadline)
    deadline.present? && deadline > Time.current ? :waiting : :expired
  end

  def waiting_detail
    return "Not connected yet" if device?
    return "Invite opened · not connected yet" if invite.revealed?

    "Invite not opened yet · expires in #{days_left}"
  end

  def expired_detail
    return "Not connected · ran out #{on(created_at + UNFETCHED_LIFETIME)}" if device?
    return "Opened, never connected · ran out #{on(invite.revealed_at + RevealLink::GRACE)}" if invite&.revealed?

    "Invite not opened yet · ran out #{on(invite&.expires_at || created_at + RevealLink::OPEN_FOR)}"
  end

  def days_left
    days = ((invite.expires_at - Time.current) / 1.day).ceil
    "#{days} #{'day'.pluralize(days)}"
  end

  # A date as the person reads it: in the zone they are on now (SPEC §4.4).
  def on(time) = time&.in_time_zone(Current.zones.zone_at(Time.current))&.strftime("%-d %b %Y")

  def photo_is_a_reasonable_image
    return unless photo.attached?

    errors.add(:photo, "needs to be an image") unless photo.content_type.to_s.start_with?("image/")
    errors.add(:photo, "is larger than 5 MB") if photo.byte_size > 5.megabytes
  end
end
