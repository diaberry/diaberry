module TimeMachine
  # Every month there is, from one grouped query over `day_stats` (SPEC §8.4.8,
  # §11). Time machine is the one screen that reads all of history, so it reads
  # sums and counts and nothing else: no `DayStat` is instantiated, `hourly` is
  # never selected, and twenty years is 7,300 rows the database adds up itself.
  #
  # Sums, never averages: a year is the sum of its months' sums, so nothing
  # here is an average of averages.
  class History
    # A month with fewer counting days than this is thin.
    THIN_BELOW = 7

    # What the database groups by.
    BY_MONTH = Arel.sql("strftime('%Y-%m', day)")
    BY_DAY = Arel.sql("strftime('%Y-%m-%d', day)")

    # What a stretch of days adds up to.
    Tally = Data.define(:readings, :in_range, :low, :reading_days, :insulin, :insulin_days, :carbs, :carb_days) do
      def self.zero = new(*members.map { 0 })
      def self.sum(tallies) = tallies.reduce(zero, :+)

      def +(other) = with(**members.index_with { public_send(it) + other.public_send(it) })
    end

    # `from` is the first day of the month that history covers: the 1st, except
    # in the month the readings began.
    Month = Data.define(:year, :number, :from, :current, :tally) do
      def date = Date.new(year, number, 1)
      def starts_late? = from.day > 1
      def current? = current
    end

    Year = Data.define(:number, :months) do
      def tally = Tally.sum(months.map(&:tally))
    end

    # One grouped row as the database answers it, before the insulin rule.
    Row = Data.define(:period, :readings, :in_range, :low, :reading_days,
                      :bolused, :bolused_days, :dosed, :dosed_days,
                      :carbs, :carb_days, :began, :any_bolus, :touched, :days)

    attr_reader :today

    def initialize(today: Current.today)
      @today = today
    end

    # What a screen drawn from this depends on: the newest row, and how many
    # there are, since a deleted day moves no timestamp.
    def stamp
      load
      @stamp
    end

    # The first day with readings on it (SPEC §8.2), as `::History` counts it,
    # taken from the same rows so it costs no query of its own.
    def first_day
      load
      @first_day
    end

    # Nothing to look back on yet: no readings, or they began today.
    def day_one? = first_day.nil? || first_day >= today

    # Every month from the first to this one, the empty ones included.
    def months
      load
      @months
    end

    def years
      @years ||= months.group_by(&:year).map { |number, in_year| Year.new(number: number, months: in_year) }
    end

    def year(number) = years.find { it.number == number }
    def month(year, number) = months.find { it.year == year && it.number == number }

    # Whether there is a day anywhere whose insulin can be told (the Insulin tab).
    def insulin? = months.any? { it.tally.insulin_days.positive? }

    # One month's days as `[ date, tally ]`, the tally nil for a day outside
    # history. Today is in, as far as it has got.
    def days(month)
      load
      span = month.date..month.date.end_of_month
      found = rows(BY_DAY, span, before: today + 1).to_h { [ it.period, tally(it) ] }

      span.map do |date|
        inside = first_day && date.between?(first_day, today)
        [ date, (found.fetch(date.iso8601) { Tally.zero } if inside) ]
      end
    end

    private

    def load
      return if @months

      found = rows(BY_MONTH, ..today, before: today)
      @first_day = found.filter_map(&:began).min&.then { Date.iso8601(it) }
      # Whether doses ever arrived at all, which only all of history can say.
      @doses = found.any? { it.any_bolus == 1 }
      @stamp = [ found.filter_map(&:touched).max, found.sum(&:days) ]
      @months = @first_day ? build_months(found.to_h { [ it.period, tally(it) ] }) : []
    end

    def build_months(tallies)
      date = @first_day.beginning_of_month
      months = []
      while date <= today
        months << Month.new(year: date.year, number: date.month, from: [ date, @first_day ].max,
                            current: date == today.beginning_of_month,
                            tally: tallies.fetch(date.strftime("%Y-%m")) { Tally.zero })
        date = date.next_month
      end
      months
    end

    # A day's insulin counts when a bolus reached us: `basal_units` falls back
    # to the scheduled profile, so a day whose doses never arrived still has a
    # basal total and would read as a drop. Where no bolus has ever arrived, the
    # basal is all there is and it counts.
    def tally(row)
      Tally.new(readings: row.readings, in_range: row.in_range, low: row.low, reading_days: row.reading_days,
                insulin: @doses ? row.bolused : row.dosed,
                insulin_days: @doses ? row.bolused_days : row.dosed_days,
                carbs: row.carbs, carb_days: row.carb_days)
    end

    # Grouped by `period`, from the first day with readings. Insulin and carbs
    # count days before `before` only: a day still going has half its doses and
    # half its meals.
    def rows(period, days, before:)
      DayStat.where(day: days)
             .where("day >= (SELECT MIN(day) FROM day_stats WHERE readings_count > 0)")
             .group(period)
             .pluck(period, *sums(before))
             .map { Row.new(*it) }
    end

    # In `Row`'s order, after the period.
    def sums(before)
      bolused = "bolus_units > 0 AND day < :before"
      dosed = "bolus_units + basal_units > 0 AND day < :before"
      [
        "SUM(readings_count)",
        "SUM(pct_target * readings_count)",
        "SUM((pct_low + pct_vlow) * readings_count)",
        "SUM(readings_count > 0)",
        "SUM(CASE WHEN #{bolused} THEN bolus_units + basal_units ELSE 0 END)",
        "SUM(#{bolused})",
        "SUM(CASE WHEN #{dosed} THEN bolus_units + basal_units ELSE 0 END)",
        "SUM(#{dosed})",
        "SUM(CASE WHEN day < :before THEN carbs_g ELSE 0 END)",
        "SUM(day < :before)",
        "MIN(CASE WHEN readings_count > 0 THEN day END)",
        "MAX(bolus_units > 0)",
        "MAX(updated_at)",
        "COUNT(*)"
      ].map { Arel.sql(DayStat.sanitize_sql([ it, { before: before } ])) }
    end
  end
end
