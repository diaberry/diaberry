# A snapshot of the scheduled basal pattern from Nightscout's profile.json.
# `schedule` is [{"minutes" => 0, "rate" => 0.85}, ...] since local midnight.
class BasalProfile < ApplicationRecord
  scope :chronological, -> { order(:starts_at) }

  # The profile in force on a given day.
  def self.active_on(date, timezone = Current.timezone)
    cutoff = date.in_time_zone(timezone).end_of_day
    where(starts_at: ..cutoff).order(starts_at: :desc).first || order(:starts_at).first
  end

  def steps
    Array(schedule).map { |s| { minutes: s["minutes"].to_i, rate: s["rate"].to_f } }
                   .sort_by { it[:minutes] }
  end

  def rate_at(minute)
    steps.reverse.find { it[:minutes] <= minute }&.fetch(:rate) || steps.first&.fetch(:rate) || 0.0
  end
end
