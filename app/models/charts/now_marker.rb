module Charts
  # Where today stops (SPEC §8.3).
  #
  # Every daily chart is drawn across a whole 24 hours, so on today the right
  # half of the plot is a future that has not happened. The marker is the line
  # between the two: the charts draw it, the pills sit against it, and the
  # scrub refuses to read past it, because there is nothing there to read.
  #
  # A past day has no cut. It is finished, and the whole plot is the day.
  class NowMarker
    attr_reader :date

    def initialize(date, today: Current.today, timezone: Current.timezone, now: Time.current)
      @date = date
      @today = today
      @timezone = timezone
      @now = now
    end

    def today? = @date == @today

    # Minutes since local midnight, or nil on a day that is over.
    def cut_minute
      return nil unless today?
      local = @now.in_time_zone(@timezone)
      local.hour * 60 + local.min
    end

    def x
      minute = cut_minute
      minute && DayGeometry.x(minute)
    end

    # The pill sits beside the marker, on whichever side of it has room - late
    # in the day there is none to the right.
    PILL_GAP = 8

    # A rough advance width per character. The charts are drawn with
    # preserveAspectRatio="none", so nothing here is exact; it only has to keep
    # the pill inside the plot.
    CHAR_WIDTH = 7.4
    PILL_PADDING = 9

    def pill_width(text) = (text.to_s.length * CHAR_WIDTH + PILL_PADDING * 2).round(1)

    def pill_x(width)
      return nil if x.nil?
      x + PILL_GAP + width > DayGeometry::WIDTH ? (x - PILL_GAP - width).round(1) : (x + PILL_GAP).round(1)
    end

    # How long ago something happened, in whole minutes, or nil when it did not
    # happen or the day is over.
    def minutes_since(time)
      return nil if time.nil? || !today?
      [ ((@now - time) / 60).floor, 0 ].max
    end
  end
end
