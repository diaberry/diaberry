module Diaberry
  # How many minutes a date actually lasted: 1440, except the two DST switch
  # days — 1380 where the clock springs forward, 1500 where it falls back —
  # and the days around a flight, anything from 0 to about 2,900 (SPEC §4.4).
  # Everything that divides by "a day" (sensor expectations, time in
  # automated, basal totals) divides by this, not by a constant, and must
  # survive a 0.
  #
  # The timeline's answer; a zone name is a timeline with one home.
  module DayLength
    def self.minutes(day, zones = Current.zones)
      Zones::Timeline.coerce(zones).minutes(day)
    end
  end
end
