module Charts
  # The thin row of dashed pills under the glucose plot: every time the user
  # told the loop to behave differently, and for how long (SPEC §8.3.5).
  #
  # Read-only, and it asks nothing of anybody. The data has been arriving all
  # along — Trio, Loop and AndroidAPS all upload a temp target, an override or
  # a profile switch as an ordinary treatment (§5.6) — so this turns rows the
  # diary already holds into the missing explanation of a day: a flat afternoon
  # at 8 mmol/L looked identical whether it was an exercise target or a
  # coincidence.
  #
  # Geometry and copy, in one place. Everything the hover card says is built
  # here rather than in the view, because the scrub bar, the phone's popup and
  # the card have to agree about what an adjustment is called.
  class AdjustmentLane
    PILL_HEIGHT = 10
    # Each row is its own pill height plus the gap under it, which is also what
    # leaves the lane a little clear of the hour labels.
    ROW_HEIGHT = PILL_HEIGHT + 5
    RADIUS = PILL_HEIGHT / 2.0

    # How far back a standing adjustment is looked for. A Loop override that is
    # still `indefinite` in the database is still running — ending one re-POSTs
    # a finite duration — and Trio's "indefinite" is a literal thirty days, so
    # thirty is the honest horizon for both (SPEC §8.3.5).
    LOOKBACK_DAYS = 30

    # Two runs that merely touch are not an overlap, so they share a row.
    TOUCH_TOLERANCE_MIN = 2

    # The two words the user sees. The data still tells `override` from
    # `profile_switch`, and the UI deliberately does not: both are the loop
    # being asked to dose differently, and a third name would be a third thing
    # to learn (Timeline.md §2). Uppercased by CSS, as the design does it.
    FAMILIES = {
      "temp_target" => "Temporary target",
      "override" => "Adjustment",
      "profile_switch" => "Adjustment"
    }.freeze

    NO_END_TIME = "no end time set".freeze

    attr_reader :units

    # `marker:` is accepted so a caller can hand every chart on the day the
    # same arguments, and deliberately ignored: a run with no end time is drawn
    # to the far edge even on today, because the now-marker already says where
    # the day has got to and stopping the pill there would say the adjustment
    # stopped.
    #
    # Minutes here are elapsed ones, from the day's first moment, and the lane
    # is as long as the day was (SPEC §4.4, §8.3); the card writes the clock.
    def initialize(day, zones: Current.zones, rows: nil, units: nil, marker: nil)
      @day = day
      @clock = Zones::Timeline.coerce(zones).day(day)
      @midnight = @clock.first
      @length = @clock.length
      @units = units || Current.user&.units
      @rows = rows || self.class.rows_for(day, ending: @clock.last)
    end

    # Yesterday and today, because a finite run crosses midnight, plus the one
    # most recent standing adjustment from up to thirty days back. Two days of
    # rows on the `(day, occurred_at)` index and one indexed `LIMIT 1` — well
    # inside SPEC §11's rule against multi-day raw reads.
    def self.rows_for(day, ending:)
      window = Treatment.adjustments.where(day: (day - 1)..day).chronological.to_a
      (window + standing(day, ending)).uniq(&:id)
    end

    # A run with no end time that began before this day did. Ordered newest
    # first and stopped after one: an older standing adjustment has been
    # superseded by definition, since none of the three apps lets two run at
    # once.
    def self.standing(day, ending)
      Treatment.adjustments
               .where(indefinite: true, day: (day - LOOKBACK_DAYS)..day)
               .where(occurred_at: ...ending)
               .order(occurred_at: :desc)
               .limit(1)
               .to_a
    end

    # No adjustments, no lane: the element is not rendered at all and the hour
    # labels tuck up under the plot. There is no "nothing today" message —
    # absence of pills is the message (Timeline.md §6).
    def any? = pills.any?

    def pills = @pills ||= build_pills

    # How tall the lane's own viewBox is. One pill height and one gap per row,
    # so the last row's gap is what holds the hour labels off.
    def height = [ row_count, 1 ].max * ROW_HEIGHT

    def row_count = pills.map(&:row).max.to_i + (pills.any? ? 1 : 0)

    # What the day's adjustments amount to, for the page's etag. A re-sync that
    # changes nothing leaves this alone; one that lands or shortens an
    # adjustment moves it, which nothing else in the day's key would notice.
    def etag = [ @rows.length, @rows.map(&:updated_at).max ]

    # `[start_minute, end_minute, label]` for the scrub bars, clipped to
    # the day the way the pills are.
    def samples
      pills.map { [ it.start_min, it.end_min, it.name ] }
    end

    # What was running at this minute, for the scrub bar's adjustment slot. The
    # latest one to have started wins: presets are activated one on top of
    # another, and the newest is the one in force.
    def pill_at(minute)
      pills.select { minute >= it.start_min && minute < it.end_min }.max_by(&:start_min)
    end

    def label_at(minute) = pill_at(minute)&.name

    # A pill as the phone places it (SPEC §8.3.7): where it starts and how wide
    # it is, as shares of the window the phone draws, and the row it sits in.
    Placement = Data.define(:pill, :x, :width, :row)

    # The same runs, drawn over the part of the day the phone shows. A run is
    # clipped to the window the way the desktop clips it to the day (SPEC
    # §8.3.5): one from yesterday starts at 0, one with no end time runs to the
    # right edge of what is drawn - on today too, since stopping it at the line
    # for now would say it had stopped - and one that begins after the window
    # draws nothing. The rows are packed again over what is left, so a run the
    # window cuts off does not leave an empty row behind.
    def pills_in(window:)
      return [] if window.zero?

      ends = []
      pills.filter_map do |pill|
        from = pill.start_min
        to = [ pill.end_min, window ].min
        next if from >= window || to <= from

        row = ends.index { |last| last <= from + TOUCH_TOLERANCE_MIN } || ends.length
        ends[row] = to
        Placement.new(pill: pill, row: row,
                      x: (from.to_f / window * 100).round(2),
                      width: ((to - from).to_f / window * 100).round(2))
      end
    end

    # The name of what is running at the cut, for the now pill that sits under
    # the glucose value on today (SPEC §8.3). Nil on a finished day, and when
    # nothing is running: the person's usual settings have no name to show.
    def running_now(marker)
      minute = marker&.cut_minute
      minute && label_at(minute)
    end

    Pill = Struct.new(:id, :x, :width, :row, :y, :height, :rx, :family_label, :name,
                      :when_text, :rows, :ends_row, :start_min, :end_min,
                      keyword_init: true) do
      def ends_row? = !!ends_row
    end

    private

    # Greedy packing, in start order: a pill goes in the first row whose last
    # pill has already ended. The lane grows downward by rows and never
    # overlaps the plot (Timeline.md §1).
    def build_pills
      ends = []
      drawable.map do |treatment, start_min, end_min|
        row = ends.index { |last| last <= start_min + TOUCH_TOLERANCE_MIN } || ends.length
        ends[row] = end_min
        pill_for(treatment, start_min, end_min, row)
      end
    end

    # Every row that has something to draw on this day, in start order.
    # A run that ended before midnight, one that has not begun yet, and one
    # with no length at all — AndroidAPS cancels a temp target by patching its
    # duration down to the minutes that actually ran, which can be none — draw
    # nothing rather than a pill of no width.
    def drawable
      @drawable ||= @rows.filter_map { |treatment|
        start_min = minutes_from_midnight(treatment)
        end_min = end_minute(treatment, start_min)
        next if end_min <= 0 || start_min >= @length
        next if end_min <= start_min

        [ treatment, start_min, end_min ]
      }.sort_by { |_, start_min, _| start_min }
    end

    def minutes_from_midnight(treatment) = ((treatment.occurred_at - @midnight) / 60.0).round

    # Where the run stops, in minutes from this day's midnight. A run with no
    # end time reaches the far edge — on today too, as the design draws it: the
    # now-marker already says where today has got to, and clipping the pill
    # there would say the adjustment stopped.
    def end_minute(treatment, start_min)
      return @length if open_ended?(treatment)
      start_min + treatment.duration_min.round
    end

    def open_ended?(treatment) = treatment.indefinite? || treatment.duration_min.nil?

    def pill_for(treatment, start_min, end_min, row)
      left = start_min.clamp(0, @length)
      right = end_min.clamp(0, @length)
      x = DayGeometry.x(left, @length)

      Pill.new(
        id: treatment.source_uid,
        x: x, width: (DayGeometry.x(right, @length) - x).round(1),
        row: row, y: row * ROW_HEIGHT, height: PILL_HEIGHT, rx: RADIUS,
        family_label: FAMILIES.fetch(treatment.kind, FAMILIES["override"]),
        name: treatment.label.presence || FAMILIES.fetch(treatment.kind),
        when_text: when_text(treatment, start_min, end_min),
        rows: metric_rows(treatment, start_min, end_min),
        ends_row: open_ended?(treatment),
        start_min: left, end_min: right
      )
    end

    # ---- copy (Timeline.md §3, all of it in this one place) --------------

    # "5:20 – 6:50 pm", "10:30 pm – 1:00 am, from yesterday", "1:20 pm onwards".
    # An en dash, and the meridiem printed once when both ends share it — two
    # of them in "5:20 pm – 6:50 pm" is a word the reader does not need twice.
    # The span itself is `Clock`'s (SPEC §4.9).
    #
    # The minutes are elapsed ones, so the clock is read off the day: after a
    # flight the lane's 18:00 is not 18:00 on the wall.
    def when_text(treatment, start_min, end_min)
      from = @clock.wall_at(start_min.clamp(0, @length))
      text =
        if open_ended?(treatment)
          "#{Clock.time(from)} onwards"
        else
          Clock.span(from, @clock.wall_at(end_min))
        end
      start_min.negative? ? "#{text}, from yesterday" : text
    end

    # Which rows the card shows, in the order the design puts them. Every one
    # is conditional: an adjustment is only as detailed as the document behind
    # it, and Trio's carries a name and a duration and nothing else (§5.6).
    #
    # Deliberately not here: separate sensitivity and carb-ratio percentages.
    # `Timeline.md` §3 lists them, and no app sends them — Loop's
    # `insulinNeedsScaleFactor` and AndroidAPS's `percentage` are both one
    # number, and that number is **Insulin**.
    def metric_rows(treatment, start_min, end_min)
      rows = []
      rows << [ "Duration", duration_text(start_min, end_min) ] unless open_ended?(treatment)

      if treatment.temporary_target?
        rows << [ "Target", target_text(treatment) ] if treatment.target_low
        rows << [ "Insulin", insulin_text(treatment) ] if treatment.percentage
      else
        rows << [ "Insulin", insulin_text(treatment) ] if treatment.percentage
        rows << [ "Target", target_text(treatment) ] if treatment.target_low
        rows << [ "Time shift", shift_text(treatment) ] if shift?(treatment)
      end

      rows << [ "Ends", NO_END_TIME ] if open_ended?(treatment)
      rows
    end

    # "1h 30m", "2h", "45m" — never decimal hours. Measured over the part of
    # the run that happened on this day, which is what the pill draws.
    def duration_text(start_min, end_min)
      minutes = end_min.clamp(0, @length) - start_min.clamp(0, @length)
      clock_duration(minutes)
    end

    def clock_duration(minutes)
      hours, mins = minutes.divmod(60)
      return "#{hours}h" if hours.positive? && mins.zero?
      return "#{hours}h #{mins}m" if hours.positive?
      "#{mins}m"
    end

    # "70% of usual", never a bare "70%": the number is relative to the user's
    # own settings and has to say so.
    def insulin_text(treatment) = "#{treatment.percentage.round}% of usual"

    # A single target, or Loop's low–high band. Through `Glucose::Units` like
    # every other glucose number on the screen (SPEC §4.1).
    def target_text(treatment)
      low = treatment.target_low
      high = treatment.target_high || low
      return Glucose::Units.format(low, units: units, with_unit: true) if same_target?(low, high)

      "#{Glucose::Units.range_label(low, high, units: units)} #{Glucose::Units.label(units)}"
    end

    # Compared after conversion: two mg/dL values a hair apart are one number
    # in mmol/L, and "6.7–6.7 mmol/L" is not a range.
    def same_target?(low, high)
      Glucose::Units.format(low, units: units) == Glucose::Units.format(high, units: units)
    end

    def shift?(treatment) = treatment.timeshift_min.present? && !treatment.timeshift_min.zero?

    # AndroidAPS alone can move the whole schedule in time, forward or back.
    # The typographic minus, as the on-board lane uses for negative IOB.
    def shift_text(treatment)
      minutes = treatment.timeshift_min.round
      sign = minutes.negative? ? "−" : ""
      "#{sign}#{clock_duration(minutes.abs)}"
    end
  end
end
