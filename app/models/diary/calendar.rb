module Diary
  # The month-grid view of a window: leading fillers, then one cell per day.
  class Calendar
    def self.for(window, user: Current.user)
      new(window, user: user)
    end

    def initialize(window, user: Current.user)
      @window = window
      @user = user
    end

    def cells
      @cells ||= filler_cells + day_cells
    end

    def day_cells
      @day_cells ||= @window.to_a.each_with_index.map do |date, index|
        DayCell.new(date: date, stat: stats[date], tags: tags[date] || [],
                    first_in_window: index.zero?, today: today,
                    minutes_elapsed: minutes_elapsed, units: units, flight: flights[date])
      end
    end

    def aggregate = @aggregate ||= Glucose::Aggregate.for_window(@window, stats: stats.values)

    def any_data? = stats.values.any?(&:any_readings?)

    def weekday_headings = %w[Mon Tue Wed Thu Fri Sat Sun]

    # The day the phone's card is about: the one asked for, or else the newest
    # with readings. A day the window does not hold is not "no day chosen", it
    # is a request that cannot be answered here: the arrow back from a day that
    # was stepped to beyond the window's edge, or an address kept from a window
    # since moved on from. It gets the usual choice, not a card that says nothing.
    def selected(date = nil)
      (day_cells.find { it.date == date } if date) || day_cells.reverse.find(&:data?) || day_cells.last
    end

    private

    def filler_cells
      leading = (@window.start_date.wday + 6) % 7
      Array.new(leading) { FillerCell.new }
    end

    def stats = @stats ||= DayStat.for_window(@window)

    def tags = @tags ||= DayTag.names_by_day(@window.dates)

    # "Flew to Tokyo", on the date the plane left, for the desktop grid's ✈
    # (SPEC §8.2). From the timeline, a handful of rows: no readings read.
    def flights
      @flights ||= (@user ? Current.zones.flights : []).to_h do |date, event|
        [ date, I18n.t(event.home? ? "zones.flew_home" : "zones.flew_to", city: event.after.city) ]
      end
    end

    def today = @today ||= (@user ? Current.today : Date.current)

    def units = @user&.units || Glucose::Units::MMOL

    def minutes_elapsed
      @minutes_elapsed ||= DayStat.minutes_elapsed(today, @user ? Current.zones : "UTC")
    end
  end
end
