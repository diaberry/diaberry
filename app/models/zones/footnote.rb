module Zones
  # The one line a report carries when some of its days were lived on another
  # clock than home (SPEC §8.7, D17): "7 of these days are in New York time",
  # or "9 of these days are in another time zone" when there was more than one
  # place. A clinician reading "breakfast at 03:00" deserves to know why.
  #
  # A day counts when the clock at its middle is not the home clock: a trip,
  # or the old home before a move. A date the clock jumped over has no middle
  # and is not counted.
  module Footnote
    module_function

    def for(dates, zones: Current.zones, home: Current.user&.timezone)
      return nil if zones.simple? || home.nil?

      home_name = ActiveSupport::TimeZone[home]&.tzinfo&.name
      away = Array(dates).filter_map do |date|
        first, last = zones.bounds(date)
        next if first == last

        stretch = zones.stretch_at(first + (last - first) / 2)
        stretch unless stretch.zone.tzinfo.name == home_name
      end
      return nil if away.empty?

      cities = away.map(&:city).uniq
      if cities.one?
        I18n.t("zones.footnote.one_place", count: away.length, city: cities.first)
      else
        I18n.t("zones.footnote.places", count: away.length)
      end
    end
  end
end
