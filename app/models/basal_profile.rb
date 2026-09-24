# A snapshot of the scheduled basal pattern from Nightscout's profile.json.
# `schedule` is [{"minutes" => 0, "rate" => 0.85}, ...] since local midnight.
class BasalProfile < ApplicationRecord
  # The whole document the AID uploaded, beside the schedule derived from it.
  # A follower app wants the ratios and the targets, and those cannot be
  # rebuilt from a basal schedule (SPEC §3.6).
  encrypts :document
  serialize :document, coder: JSON

  scope :chronological, -> { order(:starts_at) }

  # The profile in force on a given day: the last one to start before it
  # ended (SPEC §4.4).
  def self.active_on(date, zones = Current.zones)
    cutoff = Zones::Timeline.coerce(zones).bounds(date).last
    where(starts_at: ...cutoff).order(starts_at: :desc).first || order(:starts_at).first
  end

  # Memoized: BasalPath asks rate_at for all 1440 minutes of a day, and the
  # schedule never changes under an instance (rows arrive by upsert).
  def steps
    @steps ||= Array(schedule).map { |s| { minutes: s["minutes"].to_i, rate: s["rate"].to_f } }
                              .sort_by { it[:minutes] }
  end

  def rate_at(minute)
    descending_steps.find { it[:minutes] <= minute }&.fetch(:rate) || steps.first&.fetch(:rate) || 0.0
  end

  private

  def descending_steps = @descending_steps ||= steps.reverse
end
