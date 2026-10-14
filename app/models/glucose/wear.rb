module Glucose
  # How much of a period the sensor was there for (SPEC §4.6): the one
  # definition every screen shares, the consensus metric's own — the share of
  # the time the CGM was active over the period, which is over every day of it.
  #
  # A day counts toward wear when it is in the period, is not hidden by a tag
  # filter (the caller hands over the dates that are left), is on or after the
  # account's first day with readings, and is not today with no row yet.
  #
  # - Before the first day with readings the person had no sensor in Diaberry,
  #   which is not the same as a sensor that was off.
  # - A finished day is measured against the minutes it had and today against
  #   the minutes that have passed (`DayStat.minutes_elapsed`), so a row for
  #   today is already fair. Today with no row yet is left out rather than
  #   counted as none: the hours that have not happened cannot count against a
  #   period that has no row for them.
  # - Any other day with no row inside the account's history counts as none.
  #
  # Pure: the rows and the dates come in, and `first_day` and `today` default
  # to the request's own and are read only when the answer is asked for.
  class Wear
    UNSET = Object.new.freeze

    def initialize(rows, dates:, today: Current.today, first_day: UNSET)
      @rows = Array(rows)
      @dates = Array(dates)
      @today = today
      @first_day = first_day
    end

    # How many days count.
    def days = counted.length

    # The shares of those days' minutes the sensor covered, 0 when none count.
    def pct
      return 0.0 if counted.empty?
      [ @rows.sum { counted.include?(it.day) ? it.sensor_pct : 0.0 } / counted.length, 100.0 ].min
    end

    private

    def counted
      @counted ||= begin
        dated = @rows.index_by(&:day)
        floor = first_day
        @dates.select do |day|
          next false if floor.nil? || day < floor
          day != @today || dated.key?(day)
        end.to_set
      end
    end

    # The account's first day with readings. A row with readings on it is
    # itself proof that the account had begun, so a caller that holds rows the
    # database has not been asked about yet cannot be told it had not.
    def first_day
      @first_day = Current.history.first_day if @first_day.equal?(UNSET)
      [ @first_day, *@rows.select(&:any_readings?).map(&:day).min ].compact.min
    end
  end
end
