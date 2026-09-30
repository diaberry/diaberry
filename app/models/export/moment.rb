module Export
  # An instant, put the way every file in the export says it (SPEC §4.4, §8.8):
  # the clock that was on the wall when it happened, that clock's IANA name, and
  # the exact instant in UTC. One place, so the four files cannot disagree.
  #
  # The wall clock alone cannot say which of two readings is which: when the
  # clocks go back an hour happens twice, and a bolus and an SMB can share a
  # minute. `utc` settles both, and sorts.
  class Moment
    # `zones` is resolved once by the caller, not once per row: a five-year
    # export is half a million of them.
    def initialize(zones)
      @zones = zones
    end

    # [date, "HH:MM", timezone, utc]. The time is 24-hour whatever the clock
    # setting (SPEC §4.9), because spreadsheets and other tools parse it.
    def at(time)
      zone = @zones.zone_at(time)
      local = time.in_time_zone(zone)
      [ local.to_date.iso8601, local.strftime("%H:%M"), zone.tzinfo.name, time.utc.iso8601 ]
    end
  end
end
