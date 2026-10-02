module Charts
  # The day view drawn for a phone (SPEC §8.3.7): the numbers behind the second
  # drawing the page carries below 700px. The desktop's four charts are drawn in
  # a 1000-unit viewBox that a phone stretches, which squashes text and ovals
  # dots; this drawing puts round things and text in SVG with no viewBox,
  # positioned in percent, and only the paths that should stretch in a viewBox.
  # So everything here is a percentage of the plot's width (or height), or a
  # coordinate in the 1000 x 100 box a stretched path lives in.
  #
  # Every position is an **elapsed minute** on `Zones::Day`, as in the rest of
  # the day view (SPEC §4.4, §8.3.6): a day the clock changed on is drawn at its
  # real length, whole, today included.
  class PhoneDay
    # Today is drawn "so far" (SPEC §8.3.7): from midnight to the next
    # three-hour mark after now, never less than six hours.
    MIN_WINDOW = 360
    WINDOW_STEP = 180
    # Over this the axis labels every six hours rather than every three, so
    # that four to eight labels fit a phone.
    SIX_HOURLY_OVER = 1260

    # The glucose plot keeps a little air above and below the scale, so a dot at
    # either end of it is not cut in half by the plot's edge.
    Y_TOP = 4.0
    Y_SPAN = 92.0

    # The server does not know how wide the phone is. Thinned for a narrow one
    # (a plot about 320px wide), so that on a wider one the dots are a touch
    # further apart rather than a touch closer than they should be.
    DOT_GAP_PX = 3
    REFERENCE_WIDTH_PX = 320

    # The axis is thinned for the narrowest phone, a plot about 296px wide (a
    # 360px screen less the page and the card), at 12px type of about 6.6px a
    # character, with a gap of at least 8px between two labels.
    AXIS_WIDTH_PX = 296
    LABEL_CHAR_PX = 6.6
    SUP_PX = 9
    LABEL_GAP_PX = 8

    # The stretched plots' boxes, 1000 wide by 100 high.
    BOX = 1000
    OB_TOP = 8.0
    OB_BASE = 94.0
    BASAL_TOP = 8.0
    BASAL_BASE = 100.0

    # A dose is a line whose width is the bar's width in pixels, and whose
    # height is a share of the plot against the day's largest dose.
    BOLUS_FULL = 90.0
    BOLUS_MIN = 4.0
    MANUAL_PX = 5
    AUTOMATIC_PX = 3

    # An adjustment is a dashed pill 14px tall in a row 30px high, which is the
    # least a finger can be asked to hit. A run narrower than 12px on the
    # narrowest phone is drawn 12px wide (and still tappable at 32), left-aligned
    # where it began.
    LANE_ROW = 30
    LANE_PILL = 14
    LANE_NARROW_PCT = 4.1

    Tick = Data.define(:minute, :percent, :label, :sup, :sup_title, :anchor)
    Guide = Data.define(:y, :label)
    Dot = Data.define(:x, :y, :fill)
    Caret = Data.define(:x, :edge, :fill)
    Ring = Data.define(:x, :y, :fill)
    Line = Data.define(:x, :height, :width, :fill, :minute, :units, :automatic)

    # What the big number says when nobody has a finger on the chart.
    Readout = Data.define(:value, :when_text, :tone, :grey) do
      # What the stylesheet colours the number by (it takes no inline style): the
      # range it fell in, or a grey. A number with nothing behind it is the
      # lighter grey, one that is merely old the darker.
      def look = grey ? (value == "—" ? "gap" : "stale") : tone.to_s
    end

    attr_reader :day, :marker, :trace, :onboard, :basal, :bolus, :adjust

    # `average_mgdl:` is the day's average, for a past day's big number; `stale:`
    # is the loop light's (SPEC §7.2), which greys whatever claims to be now.
    def initialize(day:, marker:, trace:, onboard:, basal:, bolus:, adjust:, average_mgdl: nil, stale: false)
      @day = day
      @marker = marker
      @trace = trace
      @onboard = onboard
      @basal = basal
      @bolus = bolus
      @adjust = adjust
      @average_mgdl = average_mgdl
      @stale = stale
    end

    # ---- the window ---------------------------------------------------------

    def today? = !cut.nil?

    # Where today stops, in elapsed minutes. Nil on a day that is over.
    def cut = marker.cut_minute

    # How much of the day the plots cover, in elapsed minutes (SPEC §8.3.7).
    # A day that is over is whole. So is a day the clock changed on, today
    # included: the badge, the +1 ticks and the skipped or repeated hour only
    # make sense across the whole axis, and those days are rare. An ordinary
    # today is cut off at the next three-hour mark, so the newest reading is
    # never on the right edge.
    def window
      @window ||= if cut.nil? || !day.ordinary?
        day.length
      else
        [ day.length, [ MIN_WINDOW, (cut / WINDOW_STEP + 1) * WINDOW_STEP ].max ].min
      end
    end

    # The last minute anything is drawn at: now on today, the end of the window
    # otherwise. Nothing is drawn to the right of the line.
    def clip = cut ? [ cut, window ].min : window

    # An elapsed minute as a share of the window, 0 to 100.
    def percent(minute)
      return 0.0 if window.zero?
      (minute.to_f / window * 100).round(2)
    end

    # ---- the axis -------------------------------------------------------------

    # One row of labels under the bottom plot. An ordinary day is labelled from
    # `Clock` every three hours (six past 21 hours of window); any other day
    # takes `Zones::Day#ticks`, each with its +1 or -1. Either way, every second
    # label (or third, or fourth) is dropped when the labels would touch on the
    # narrowest phone: "00:00" and "03:00" on a 24-hour clock are 33px wide each,
    # and a 30-hour day has a label every 30px.
    def ticks
      @ticks ||= spaced(day.ordinary? ? hourly_ticks : day.ticks.map { tick(it.elapsed, it.label, it.sup, it.sup_title) })
    end

    # The hairlines through every plot: the labels' minutes, but not the left edge.
    def grid = ticks.drop(1).map(&:percent)

    # ---- glucose ----------------------------------------------------------------

    # Percent down the glucose plot, on the fixed scale of SPEC §8.3 (2.6 to
    # 18 mmol/L) so that days stay comparable.
    def y_percent(mgdl)
      clamped = mgdl.clamp(DayTrace::V_MIN_MGDL, DayTrace::V_MAX_MGDL)
      (Y_TOP + (DayTrace::V_MAX_MGDL - clamped) / (DayTrace::V_MAX_MGDL - DayTrace::V_MIN_MGDL) * Y_SPAN).round(2)
    end

    # The person's own two lines. Very high (13.9) is a fixed threshold they
    # cannot change, and very low has no line either, so neither is drawn here;
    # the desktop's chart keeps all three. The plot carries no numbers: the cursor
    # and the trace ran through them, so what the lines are is said in the
    # heading (`range_label`).
    def guides
      [ trace.low, trace.high ].map { Guide.new(y: y_percent(it), label: Glucose::Units.format(it, units: trace.units)) }
    end

    # The two lines in words, for the Glucose heading: "3.9 to 10.0", in the
    # reader's unit. "to" is how the app writes a range elsewhere ("19 Sep to
    # 2 Oct").
    def range_label = guides.map(&:label).join(" to ")

    # The white target band: one rectangle, the person's own range (SPEC §8.3.5).
    def band_top = y_percent(trace.high)
    def band_height = (y_percent(trace.low) - y_percent(trace.high)).round(2)

    # One dot per reading, thinned only where neighbours would sit closer than
    # about three pixels.
    def dots
      thinned.select { it.last == :dot }.map do |minute, value, _|
        Dot.new(x: percent(minute), y: y_percent(value), fill: trace.fill_for(value))
      end
    end

    # A reading off the scale is a caret at the edge, not a dot pinned to it
    # (SPEC §8.3).
    def carets
      thinned.reject { it.last == :dot }.map do |minute, value, edge|
        Caret.new(x: percent(minute), edge: edge, fill: trace.fill_for(value))
      end
    end

    def axis_top_label = trace.axis_top_label

    # [minute, mgdl, percent down the plot] for every reading, so a finger can
    # land on any of them; the thinned dots are only what is drawn.
    def readings
      @readings ||= trace.all_samples.select { it.first <= window }
                         .map { |minute, value| [ minute, value, y_percent(value).round(1) ] }
    end

    # The ring on the newest reading, on today (SPEC §8.3): where the day is up
    # to. Grey when the loop has gone quiet or the reading has gone old.
    def end_ring
      return nil unless today?
      minute, value = trace.all_samples.last
      return nil if minute.nil?

      Ring.new(x: percent(minute), y: y_percent(value), fill: grey? ? "var(--ink-300)" : trace.fill_for(value))
    end

    # The big number at rest (SPEC §8.3.7). Today: the newest reading, with the
    # rules the desktop pill has, so the age leads and the number greys from 15
    # minutes and a reading at the sensor's ceiling says HIGH. A past day: its
    # average.
    def readout
      @readout ||= today? && (pill = trace.now_pill) ? now_readout(pill) : average_readout
    end

    # The adjustment running at the cut, for the chip under the number. Nobody
    # asks what was running at the end of a finished day.
    def running_pill = today? ? adjust.pill_at(cut) : nil

    def running_adjustment = running_pill&.name

    # ---- the adjustments lane ----------------------------------------------------

    # Under the glucose plot, and not drawn at all on a day without any: absence
    # of pills is the message (SPEC §8.3.5).
    def lane = @lane ||= adjust.pills_in(window: window)

    def lane? = lane.any?

    def lane_height = (lane.map(&:row).max.to_i + 1) * LANE_ROW

    # Greyed because the loop has gone quiet or the newest reading is old:
    # either way, "now" is no longer a word we can stand behind.
    def grey? = @stale || trace.stale?

    # ---- on board ---------------------------------------------------------------

    # No samples, no plot and no heading, exactly as on the desktop (SPEC §8.3.4).
    def onboard? = onboard.any?

    def onboard_title = onboard.carbs? ? "On board" : "Insulin on board"

    # The heading at rest: what is on board now on today, each half only when
    # there is any of it and the loop has spoken lately; on a past day, the
    # keys to the two lines.
    def onboard_idle
      if today?
        now = onboard.now_values
        { iob: (format("%.1f U", now[:iob]) if now[:iob]),
          cob: (("#{now[:cob].round} g" if now[:cob]) if onboard.carbs?) }
      else
        { iob: "IOB", cob: ("COB" if onboard.carbs?) }
      end
    end

    # The loop's own numbers, on the 5-minute grid `OnBoardLane` resamples them
    # onto, as paths in the 1000 x 100 box over the window (SPEC §8.3.4).
    def onboard_paths
      rows = onboard.samples.select { it.first <= clip }
      iob = runs(rows) { it[1] }
      cob = onboard.carbs? ? runs(rows) { it[2] } : []

      { iob: iob.map { trace_path(it) { |v| onboard_y(v) } }.join(" "),
        cob: cob.map { trace_path(it) { |v| carb_y(v) } }.join(" "),
        cob_fill: cob.map { |run|
          "#{trace_path(run) { |v| carb_y(v) }} L #{box_x(run.last.first)} #{onboard_zero} " \
            "L #{box_x(run.first.first)} #{onboard_zero} Z"
        }.join(" "),
        zero: onboard_zero }
    end

    # ---- basal --------------------------------------------------------------------

    # The step line and its tint, in the box, up to the cut. The loop's schedule
    # past it is not data yet.
    def basal_paths
      spans = basal.segments.filter_map do |segment|
        to = [ segment.end_min, clip ].min
        [ segment.start_min, to, segment.rate ] if segment.start_min < to
      end
      return { step: "", area: "" } if spans.empty?

      step = spans.each_with_index.map { |(from, to, rate), index|
        "#{index.zero? ? 'M' : 'L'} #{box_x(from)} #{basal_y(rate)} L #{box_x(to)} #{basal_y(rate)}"
      }.join(" ")
      { step: step,
        area: "#{step} L #{box_x(spans.last[1])} #{BASAL_BASE} L #{box_x(spans.first[0])} #{BASAL_BASE} Z" }
    end

    # Units delivered up to an elapsed minute, for "7.8 U so far".
    def basal_units_until(minute)
      basal.segments.sum { it.rate * [ [ minute, it.end_min ].min - it.start_min, 0 ].max / 60.0 }
    end

    # The heading at rest: today, the rate running now and the units so far;
    # a past day, the total.
    def basal_idle
      return { rate: nil, total: basal.note } unless today?

      rate = basal.rate_now(marker)
      { rate: (format("%.2f U/hr", rate) if rate),
        total: format("%.1f U so far", basal_units_until(cut)) }
    end

    # ---- bolus --------------------------------------------------------------------

    def bolus_idle = bolus.note(today: today?)

    # A dose is a vertical line from the baseline, as wide in pixels as its bar
    # is on the desktop, as tall as its share of the day's largest dose
    # (automated ones included, SPEC §8.3.2).
    def bolus_lines
      bolus.bars.map do |bar|
        Line.new(x: percent(bar.minute),
                 height: [ BOLUS_MIN, (bar.units / bolus.scale * BOLUS_FULL).round(1) ].max,
                 width: bar.automatic ? AUTOMATIC_PX : MANUAL_PX, fill: bar.fill,
                 minute: bar.minute, units: bar.units, automatic: bar.automatic)
      end
    end

    # ---- the clock change ----------------------------------------------------------

    def jump = day.jump

    def jump_percent = jump && percent(jump.elapsed)

    private

    def hourly_ticks
      step = window > SIX_HOURLY_OVER ? 360 : WINDOW_STEP
      (0...window).step(step).map { tick(it, Clock.hour(it / 60)) }
    end

    # The first label starts at the left edge and the last may end at the right
    # one; the others are centred on their hairline.
    def tick(minute, label, sup = nil, sup_title = nil)
      share = percent(minute)
      anchor = share < 4 ? "start" : (share > 94 ? "end" : "middle")
      Tick.new(minute: minute, percent: share, label: label, sup: sup, sup_title: sup_title, anchor: anchor)
    end

    # The labels to draw: all of them if they fit, else every second, third or
    # fourth, so the ones that stay are evenly spaced. How far each label reaches
    # either side of its tick depends on how it is anchored.
    #
    # A label that carries a +1 or -1 is the one saying which date the clock was
    # on, so of the ways to drop every second one, the one that keeps the most of
    # those wins (the first label, flush with the edge, is the tie-break).
    def spaced(candidates)
      every = (1..candidates.length).find { |n| fits?(candidates.each_slice(n).map(&:first)) } || 1
      return candidates if every == 1

      start = (0...every).max_by { |offset| [ every_nth(candidates, every, offset).count(&:sup), -offset ] }
      every_nth(candidates, every, start)
    end

    def every_nth(candidates, every, offset)
      candidates.each_with_index.select { |_, index| index >= offset && (index - offset) % every == 0 }.map(&:first)
    end

    def fits?(labels)
      labels.each_cons(2).all? do |left, right|
        gap = (right.minute - left.minute) * AXIS_WIDTH_PX.to_f / window
        gap >= reach(left, :right) + reach(right, :left) + LABEL_GAP_PX
      end
    end

    # How far a label's text runs to one side of its tick.
    def reach(tick, side)
      width = tick.label.length * LABEL_CHAR_PX + (tick.sup ? SUP_PX : 0)
      case tick.anchor
      when "start" then side == :right ? width : 0
      when "end" then side == :left ? width : 0
      else width / 2
      end
    end

    # [minute, mgdl, :dot | :top | :bottom], each kind thinned on its own.
    def thinned
      @thinned ||= begin
        gap = [ (DOT_GAP_PX * window / REFERENCE_WIDTH_PX.to_f).floor, 1 ].max
        last = {}
        trace.all_samples.filter_map do |minute, value|
          next nil if minute > window

          kind = if value.between?(DayTrace::V_MIN_MGDL, DayTrace::V_MAX_MGDL) then :dot
          else value > DayTrace::V_MAX_MGDL ? :top : :bottom
          end
          next nil if last[kind] && minute - last[kind] < gap

          last[kind] = minute
          [ minute, value, kind ]
        end
      end
    end

    def now_readout(pill)
      age = trace.age_minutes
      lead = age && age >= DayTrace::AGE_SHOWN_FROM ? "#{age} min ago" : "Now"
      # A reading at the sensor's ceiling says HIGH, and says what that means.
      over = pill.value == "HIGH"

      Readout.new(value: pill.value, when_text: over ? "#{lead} · #{pill.qualifier}" : lead,
                  tone: pill.tone, grey: grey?)
    end

    def average_readout
      Readout.new(value: Glucose::Units.format(@average_mgdl, units: trace.units), when_text: "Day average",
                  tone: (Glucose::Buckets.classify(@average_mgdl, low: trace.low, high: trace.high) if @average_mgdl),
                  grey: @average_mgdl.nil?)
    end

    # ---- the stretched plots' coordinates --------------------------------------------

    def box_x(minute) = window.zero? ? 0.0 : (minute.to_f / window * BOX).round(1)

    # Both series are measured from one zero line, as on the desktop (SPEC
    # §8.3.4): insulin on its own ceiling, carbs on theirs, growing upward from
    # where insulin is zero.
    def onboard_y(value)
      span = onboard.insulin_top - onboard.insulin_bottom
      (OB_BASE - (value - onboard.insulin_bottom) / span * (OB_BASE - OB_TOP)).round(2)
    end

    def onboard_zero = onboard_y(0.0)

    def carb_y(grams) = (onboard_zero - grams / onboard.carb_scale * (onboard_zero - OB_TOP)).round(2)

    def basal_y(rate) = (BASAL_BASE - [ rate / basal.scale, 1.0 ].min * (BASAL_BASE - BASAL_TOP)).round(2)

    # A run of two or more consecutive grid points the loop had something to say
    # about; a lone point is not a line, and a silent stretch breaks the path.
    def runs(rows)
      grouped = []
      current = []
      rows.each do |row|
        value = yield row
        if value.nil?
          grouped << current if current.length > 1
          current = []
        else
          current << [ row.first, value ]
        end
      end
      grouped << current if current.length > 1
      grouped
    end

    def trace_path(run)
      run.each_with_index.map { |(minute, value), index|
        "#{index.zero? ? 'M' : 'L'} #{box_x(minute)} #{yield(value)}"
      }.join(" ")
    end
  end
end
