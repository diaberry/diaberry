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

    # `day:` is the day view's `Zones::Day`: the cut is then the elapsed
    # minute, on the same axis as everything the day view draws (SPEC §8.3).
    def initialize(date, today: Current.today, zones: Current.zones, now: Time.current, day: nil)
      @date = date
      @today = today
      @zones = Zones::Timeline.coerce(zones)
      @now = now
      @day = day
    end

    def today? = @date == @today

    # Where now is on the day's axis, or nil on a day that is over.
    def cut_minute
      return nil unless today?
      @day ? @day.elapsed(@now).clamp(0, @day.length) : @zones.clock_minute(@now)
    end

    def x
      minute = cut_minute
      minute && DayGeometry.x(minute, @day&.length || DayGeometry::MINUTES)
    end

    # The pill sits beside the marker, on whichever side of it has room - late
    # in the day there is none to the right.
    PILL_GAP = 8

    # A rough advance width per character. The charts are drawn with
    # preserveAspectRatio="none", so nothing here is exact; it only has to keep
    # the pill inside the plot.
    CHAR_WIDTH = 7.4
    PILL_PADDING = 9
    # A second pill stacks under the first: its 22 of height and a 6 gap.
    PILL_STEP = 28

    def pill_width(text) = (text.to_s.length * CHAR_WIDTH + PILL_PADDING * 2).round(1)

    # `room:` is the widest pill in a stack, so pills stacked at one marker
    # all take the same side of it rather than splitting across the line.
    def pill_x(width, room: width)
      return nil if x.nil?
      x + PILL_GAP + room > DayGeometry::WIDTH ? (x - PILL_GAP - width).round(1) : (x + PILL_GAP).round(1)
    end

    # How long ago something happened, in whole minutes, or nil when it did not
    # happen or the day is over.
    def minutes_since(time)
      return nil if time.nil? || !today?
      [ ((@now - time) / 60).floor, 0 ].max
    end
  end
end
