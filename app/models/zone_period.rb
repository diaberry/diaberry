# A stretch of someone's life on one clock (SPEC §3.23): a home, from the day
# they moved there, or a trip laid over it. `Zones::Timeline` reads the whole
# table and answers which day and hour every moment is filed and drawn under.
#
# The table is a handful of rows for life and always loaded whole: `city` and
# `zone` are encrypted without determinism, so they cannot be queried by value
# anyway.
class ZonePeriod < ApplicationRecord
  KINDS = %w[home trip].freeze

  encrypts :city, :zone

  scope :homes, -> { where(kind: "home") }
  scope :trips, -> { where(kind: "trip") }

  validates :kind, inclusion: { in: KINDS }
  validates :city, presence: true
  validate  :zone_is_a_real_zone
  validates :start_minute, :end_minute,
            numericality: { only_integer: true, in: 0...Clock::DAY }, allow_nil: true
  validate  :trip_has_both_ends
  validate  :trips_do_not_overlap
  validate  :moves_run_forward

  # Every day and hour on every screen may have moved, so every page's ETag
  # has to turn over (SPEC §8.0): they all carry the user's `updated_at`.
  after_save :timeline_changed
  after_destroy :timeline_changed

  # The name a zone gets when nobody picked one: its IANA identifier's last
  # part, "America/New_York" -> "New York".
  def self.city_for(zone) = zone.to_s.split("/").last.to_s.tr("_", " ")

  # The first home, written the moment the account exists. Nothing reads it
  # yet that `users.timezone` did not already answer; it is what a later move
  # chains from.
  def self.first_home!(zone)
    homes.first || create!(kind: "home", zone: zone, city: city_for(zone))
  end

  # `users.timezone` is the latest home, mirrored (SPEC §3.1). Whatever
  # writes the column writes the home with it.
  def self.follow_home!(zone)
    latest = homes.to_a.max_by { it.starts_at || Time.at(0) }
    return first_home!(zone) if latest.nil?
    return latest if latest.zone == zone

    latest.update!(zone: zone, city: city_for(zone))
    latest
  end

  def home? = kind == "home"
  def trip? = kind == "trip"

  private

  def zone_is_a_real_zone
    errors.add(:zone, "is not a time zone") if zone.blank? || ActiveSupport::TimeZone[zone].nil?
  end

  def trip_has_both_ends
    return unless trip?

    if starts_at.nil? || ends_at.nil?
      errors.add(:base, "A trip needs an arrival and a return")
    elsif ends_at <= starts_at
      errors.add(:ends_at, "is before the arrival")
    end
  end

  # Back to back is fine; one trip inside another is not (SPEC §4.4). Checked
  # in Ruby, over the whole table, for the reason at the top.
  def trips_do_not_overlap
    return unless trip? && starts_at && ends_at && ends_at > starts_at

    clash = self.class.trips.where.not(id: id).find { starts_at < it.ends_at && ends_at > it.starts_at }
    errors.add(:base, "This overlaps the #{clash.city} trip") if clash
  end

  def moves_run_forward
    return unless home?

    others = self.class.homes.where.not(id: id).to_a
    if starts_at.nil?
      errors.add(:starts_at, "is only empty for the first home") if others.any? { it.starts_at.nil? }
    elsif others.any? { it.starts_at && it.starts_at >= starts_at }
      errors.add(:starts_at, "is before the last move")
    end
  end

  def timeline_changed
    Current.zones = nil
    User.sole_user&.touch
  end
end
