class NightscoutConnection < ApplicationRecord
  AUTH_KINDS = %w[api_secret token].freeze
  STATUSES   = %w[unverified ok unauthorized unreachable].freeze

  belongs_to :user

  encrypts :url
  encrypts :api_secret

  validates :status, inclusion: { in: STATUSES }
  validates :auth_kind, inclusion: { in: AUTH_KINDS }, allow_blank: true
  validate  :url_is_http

  before_validation :normalize_url
  # The cached probe conclusions describe one instance; a new address or
  # secret may be a different one, so the next import probes afresh. So does
  # the place an interrupted history import got to: it is a place in *that*
  # instance's history.
  before_save do
    if url_changed? || api_secret_changed?
      self.capabilities = nil
      self.backfill_span = nil
    end
  end

  def ok? = status == "ok"

  # Whether the five-minute poll still has a reason to call this instance. Nil
  # is Sidecar's answer: read it until the person says otherwise. A deadline is
  # Default's overlap, after which the row itself goes (SPEC §3.3).
  def reading? = read_until.nil? || read_until > Time.current

  def host
    return nil if url.blank?
    URI.parse(url).host
  rescue URI::InvalidURIError
    nil
  end

  # Whether the address held now is the site the saved one named: the same
  # scheme, host and port, however either was written. The secret was typed for
  # that site and goes to that site only, so a blank secret field means
  # "unchanged" only while this is true (SPEC §6.5). A different scheme counts as
  # a different site: a secret saved for https must not follow the address to
  # plain http.
  def same_site_as_saved?
    saved = site_of(url_in_database)
    saved.present? && saved == site_of(url)
  end

  # The one-line status the profile page and diary empty state show.
  def status_line
    case status
    when "ok"
      last_synced_at ? "Connected to Nightscout, last synced #{time_ago}" : "Connected to Nightscout"
    when "unauthorized" then "Nightscout said the secret is wrong."
    when "unreachable"  then last_error.presence || "That address didn't answer."
    else "Not connected yet."
    end
  end

  private

  def time_ago
    ActionController::Base.helpers.time_ago_in_words(last_synced_at) + " ago"
  end

  def normalize_url
    return if url.blank?
    value = normalized(url)
    # Assigning an encrypted attribute marks it dirty even when the plaintext
    # is identical — which would re-encrypt on every save and make url_changed?
    # useless as a signal (the capabilities cache hangs off it).
    self.url = value unless url == value
  end

  def normalized(value)
    value = value.strip
    value = "https://#{value}" unless value.match?(%r{\Ahttps?://}i)
    value.sub(%r{/+\z}, "")
  end

  def site_of(value)
    return if value.blank?

    uri = URI.parse(normalized(value))
    [ uri.scheme.downcase, uri.host.downcase, uri.port ] if uri.host.present?
  rescue URI::InvalidURIError
    nil
  end

  def url_is_http
    return if url.blank?
    uri = URI.parse(url)
    errors.add(:url, "needs to be an http or https address") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:url, "is not a web address")
  end
end
