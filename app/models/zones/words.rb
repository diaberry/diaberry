module Zones
  # How the time zone screens write a date, a stretch of dates and a
  # difference between two clocks (SPEC §8.8), the design's `dm`, `dmy`,
  # `range` and `delta`. Clock times go through `Clock`.
  module Words
    MONTHS = Window::MONTHS

    module_function

    # "26 Aug", and "26 Aug 2025" in any other year than this one.
    def date(day, today: Current.today) = "#{day.day} #{MONTHS[day.month - 1]}#{year(day, today)}"

    # "12–26 Aug", "30 Aug – 2 Sep", "28 Dec 2025 – 3 Jan".
    def range(from, to, today: Current.today)
      return date(from, today: today) if from == to
      if from.month == to.month && from.year == to.year
        "#{from.day}–#{to.day} #{MONTHS[to.month - 1]}#{year(to, today)}"
      else
        "#{from.day} #{MONTHS[from.month - 1]}#{year(from, today) if from.year != to.year} – " \
          "#{to.day} #{MONTHS[to.month - 1]}#{year(to, today)}"
      end
    end

    # "+7 h", "−5 h 30 min", "Same time": `zone` against `home`, now.
    def delta(zone, home, at: Time.current)
      minutes = (offset(zone, at) - offset(home, at)) / 60
      return I18n.t("zones.profile.same_time") if minutes.zero?

      hours, mins = minutes.abs.divmod(60)
      text = [ ("#{hours} h" if hours.positive?), ("#{mins} min" if mins.positive?) ].compact.join(" ")
      "#{minutes.positive? ? '+' : '−'}#{text}"
    end

    # What the clock there reads now, in the account's clock.
    def now_in(zone, at: Time.current)
      local = at.in_time_zone(zone)
      Clock.time(local.hour * 60 + local.min)
    end

    def offset(zone, at) = at.in_time_zone(zone).utc_offset

    def year(day, today) = day.year == today.year ? "" : " #{day.year}"
  end
end
