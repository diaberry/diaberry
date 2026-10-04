module Charts
  # The fourth daily chart: insulin and carbs still on board across the day
  # (SPEC §8.3.4). The numbers are the loop's own, read off `on_board_samples`
  # exactly as it uploaded them (SPEC §5.8) — Diaberry works nothing out here.
  # Geometry only, and two things a local reconstruction could not draw:
  #
  # - a value **below zero**, which the loop's net IOB is about a quarter of
  #   the time, whenever it has been holding delivery back;
  # - a **gap**, where the loop was off or the phone was out of range. A
  #   straight line across a silent hour would be an invention.
  #
  # Two series on one plot with two different units, so each is scaled to its
  # own ceiling. That is a liberty a chart usually should not take, and it is
  # the right one here: the question the lane answers is *when* insulin and
  # carbs overlap, not how many units one gram is worth. Neither axis is
  # labelled, for the same reason — the scrub gives the numbers. What they do
  # share is the zero line, so "above zero" means the same thing on both.
  class OnBoardLane
    HEIGHT = 100
    TOP = 8
    BASELINE = 92
    FULL_HEIGHT = BASELINE - TOP
    # Five minutes is finer than a 954-unit-wide plot can show, and it is the
    # loop's own cycle, so a grid point almost always has a sample beside it.
    STEP_MIN = 5
    # The largest gap observed live between two devicestatus documents is 15
    # minutes (lib/reference/NIGHTSCOUT-DATA.md §4). Past that the loop was not
    # reporting, and the lane says so by leaving the plot empty rather than
    # joining up.
    GAP_MIN = 15
    # Never scale to less than this, or one small dose fills the plot and a
    # quiet afternoon looks like a crisis. Four units and sixty grams are an
    # ordinary meal's worth, so a day under them reads as the small day it was.
    MIN_INSULIN_SCALE = 4.0
    MIN_CARB_SCALE = 60.0
    CARB_SCALE_STEP = 10.0

    attr_reader :carbs

    # `carbs:` is the user's preference, not a question about the data: with it
    # off the lane draws insulin alone and says so in its title (SPEC §4.8).
    #
    # The lane runs from the day's first moment to its last, however long the
    # clock made it (SPEC §4.4, §8.3): minutes here are elapsed ones.
    def initialize(day, zones: Current.zones, samples: nil, carbs: true, marker: nil)
      @midnight, ending = Zones::Timeline.coerce(zones).bounds(day)
      @length = ((ending - @midnight) / 60).round
      @carbs = carbs
      @marker = marker
      @rows = samples || self.class.samples_for(day, midnight: @midnight, ending: ending)
    end

    # The 00:00 grid point needs a neighbour, and its nearest is the last
    # sample of the day before — so the tail of yesterday is read too, bounded
    # by the gap the lane would refuse to draw across anyway. Still one day's
    # worth of rows on one index, so §11.2 holds.
    def self.samples_for(day, midnight:, ending:)
      OnBoardSample.where(day: (day - 1)..day)
                   .where(sampled_at: (midnight - GAP_MIN.minutes)..ending)
                   .chronological
                   .pluck(:sampled_at, :iob, :cob)
    end

    def title = carbs? ? "Insulin & carbs on board" : "Insulin on board"

    def carbs? = @carbs

    # No samples, no lane: the same rule §4.7 uses for the "Time in automated"
    # tile, rather than showing someone without a loop an empty plot.
    def any? = insulin_series.any? { !it.nil? }

    # What the day's rows amount to, for the page's etag. A re-sync that
    # changes nothing leaves this alone; one that lands a sample for the day
    # moves it, which nothing else in the key would notice. Deliberately not
    # `maximum(:updated_at)` — the paging overlap re-upserts the boundary
    # documents every time and would bump that on every sync (SPEC §5.8).
    def etag = [ @rows.length, @rows.last&.first ]

    # What is on board right now, for the pill against the marker. Each half is
    # dropped at zero rather than printed: "0 g on board" is not news, and a
    # negative IOB is the loop holding delivery back, which is not something on
    # board either. The whole pill goes when the loop has said nothing for
    # GAP_MIN - the same silence the lane refuses to draw across.
    def now_values
      blank = { iob: nil, cob: nil }
      return blank if @marker.nil? || @marker.cut_minute.nil?

      at, iob, cob = @rows.last
      return blank if at.nil?
      age = @marker.minutes_since(at)
      return blank if age.nil? || age > GAP_MIN

      { iob: (iob if iob.to_f.positive?), cob: (cob if cob.to_f.positive?) }
    end

    def minutes = @minutes ||= (0..@length).step(STEP_MIN).to_a

    def insulin_series = resampled.map { it&.first }

    def carb_series = resampled.map { it&.last }

    # The insulin axis, top and bottom. `insulin_bottom` is zero on any day the
    # loop never went into insulin debt, which is what keeps the geometry of
    # such a day identical to what it was before these numbers arrived.
    def insulin_top = scale[:top]
    def insulin_bottom = scale[:bottom]

    # Where zero sits — the line both series are measured from.
    def zero_y = y_for(0.0)

    def carb_scale
      @carb_scale ||= [
        MIN_CARB_SCALE,
        (carb_series.compact.max.to_f / CARB_SCALE_STEP).ceil * CARB_SCALE_STEP
      ].max
    end

    def insulin_path = @insulin_path ||= path(insulin_series) { y_for(it) }

    def carb_path = @carb_path ||= path(carb_series) { carb_y(it) }

    # The tint under the COB line, closed along the zero line the insulin
    # curve is measured from — not along the bottom of the plot, which is
    # somewhere below zero on a day the loop went into insulin debt.
    def carb_fill_path
      runs(carb_series).map { |run|
        first = run.first.first
        last = run.last.first
        "#{trace(run) { carb_y(it) }} L #{x(last)} #{zero_y} " \
          "L #{x(first)} #{zero_y} Z"
      }.join(" ")
    end

    # [minute, units on board, grams on board] on the sampling grid, with a
    # null wherever the loop said nothing near enough to that minute.
    def samples
      resampled.each_with_index.map do |pair, index|
        [ minutes[index], pair&.first&.round(3), pair&.last&.round(2) ]
      end
    end

    private

    # One pass over the day's rows, one pass over the grid: for each grid
    # minute the *nearest* sample within GAP_MIN, or nothing. Nearest rather
    # than interpolated, because the value shown should be one the loop
    # actually reported.
    def resampled
      @resampled ||= begin
        points = @rows.map { |at, iob, cob| [ ((at - @midnight) / 60.0), iob, cob ] }
        cursor = 0
        minutes.map do |minute|
          cursor += 1 while cursor + 1 < points.length && points[cursor + 1][0] <= minute
          nearest(points, cursor, minute)
        end
      end
    end

    # The sample at the cursor and the one after it are the only candidates:
    # the walk leaves the cursor on the last point at or before this minute.
    def nearest(points, cursor, minute)
      best = [ points[cursor], points[cursor + 1] ].compact
                                                   .min_by { (it[0] - minute).abs }
      return nil if best.nil? || (best[0] - minute).abs > GAP_MIN
      [ best[1], best[2] ]
    end

    # Both series are measured from one zero line, so the insulin scale has to
    # hold whatever the day reached in either direction. `bottom` is zero on a
    # day that never went negative, which puts the zero line back on the
    # baseline and leaves the plot looking exactly as it did.
    def scale
      @scale ||= begin
        values = insulin_series.compact
        peak = [ values.max.to_f, 0.0 ].max
        trough = [ values.min.to_f, 0.0 ].min
        { top: [ MIN_INSULIN_SCALE, peak.ceil ].max.to_f, bottom: trough.floor.to_f }
      end
    end

    def y_for(value)
      span = scale[:top] - scale[:bottom]
      (BASELINE - ((value - scale[:bottom]) / span) * FULL_HEIGHT).round(1)
    end

    # Carbs keep their own ceiling but grow upward from the shared zero line,
    # so the height left for them is whatever is above it.
    def carb_y(grams)
      (zero_y - (grams / carb_scale) * (zero_y - TOP)).round(1)
    end

    # A run of two or more consecutive grid points the loop had something to
    # say about. A lone point is not a line and draws nothing.
    def runs(series)
      grouped = []
      current = []
      series.each_with_index do |value, index|
        if value.nil?
          grouped << current if current.length > 1
          current = []
        else
          current << [ minutes[index], value ]
        end
      end
      grouped << current if current.length > 1
      grouped
    end

    # Each run is its own subpath, so a silent stretch is a break in the line
    # rather than a straight segment across it.
    def path(series, &)
      runs(series).map { trace(it, &) }.join(" ")
    end

    def trace(run)
      run.each_with_index.map { |(minute, value), index|
        "#{index.zero? ? 'M' : 'L'} #{x(minute)} #{yield(value)}"
      }.join(" ")
    end

    def x(minute) = DayGeometry.x(minute, @length)
  end
end
