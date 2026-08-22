module Diaberry
  # How many minutes a calendar day actually has in a zone: 1440, except the
  # two DST switch days — 1380 where the clock springs forward, 1500 where it
  # falls back. Everything that divides by "a day" (sensor expectations, time
  # in automated, basal totals) divides by this, not by a constant.
  module DayLength
    def self.minutes(day, timezone)
      zone = timezone.is_a?(ActiveSupport::TimeZone) ? timezone : ActiveSupport::TimeZone[timezone.to_s]
      zone ||= Time.zone
      start_of_day = day.in_time_zone(zone).beginning_of_day
      start_of_next = (day + 1).in_time_zone(zone).beginning_of_day
      ((start_of_next - start_of_day) / 60).round
    end
  end
end
