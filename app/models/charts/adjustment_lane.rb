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
  # here rather than in the view, because the phone's scrub bar and the card
  # have to agree about what an adjustment is called.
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
    def initialize(day, timezone: Current.timezone, rows: nil, units: nil, marker: nil)
      @day = day
      @midnight = day.in_time_zone(timezone).beginning_of_day
      @units = units || Current.user&.units
      @rows = rows || self.class.rows_for(day, midnight: @midnight)
    end

    # Yesterday and today, because a finite run crosses midnight, plus the one
    # most recent standing adjustment from up to thirty days back. Two days of
    # rows on the `(day, occurred_at)` index and one indexed `LIMIT 1` — well
    # inside SPEC §11's rule against multi-day raw reads.
    def self.rows_for(day, midnight:)
      window = Treatment.adjustments.where(day: (day - 1)..day).chronological.to_a
      (window + standing(day, midnight)).uniq(&:id)
    end

    # A run with no end time that began before this day did. Ordered newest
    # first and stopped after one: an older standing adjustment has been
    # superseded by definition, since none of the three apps lets two run at
    # once.
    def self.standing(day, midnight)
      Treatment.adjustments
               .where(indefinite: true, day: (day - LOOKBACK_DAYS)..day)
               .where(occurred_at: ...(midnight + 1.day))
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

    # `[start_minute, end_minute, label]` for the phone's scrub bar, clipped to
    # the day the way the pills are.
    def samples
      pills.map { [ it.start_min, it.end_min, it.name ] }
    end

    # The target each run asked the loop to aim at, for the band that follows
    # them (SPEC §8.3.5). Only the runs that carry one: a profile switch that
    # moves a percentage and nothing else leaves the target where it was, and a
    # band that shifted for it would be saying something the loop never said.
    #
    # The high end of a range is the one that matters, because it is the band's
    # ceiling that moves. Trio and AndroidAPS send a single number as both ends.
    def target_runs
      @target_runs ||= drawable.filter_map do |treatment, start_min, end_min|
        target = treatment.target_high || treatment.target_low
        next if target.nil?

        TargetRun.new(start_min: start_min.clamp(0, DayGeometry::MINUTES),
                      end_min: end_min.clamp(0, DayGeometry::MINUTES),
                      target_mgdl: target)
      end
    end

    # What was running at this minute, for the scrub bar's adjustment slot. The
    # latest one to have started wins: presets are activated one on top of
    # another, and the newest is the one in force.
    def label_at(minute)
      pills.select { minute >= it.start_min && minute < it.end_min }
           .max_by(&:start_min)&.name
    end

    TargetRun = Struct.new(:start_min, :end_min, :target_mgdl, keyword_init: true)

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
        next if end_min <= 0 || start_min >= DayGeometry::MINUTES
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
      return DayGeometry::MINUTES if open_ended?(treatment)
      start_min + treatment.duration_min.round
    end

    def open_ended?(treatment) = treatment.indefinite? || treatment.duration_min.nil?

    def pill_for(treatment, start_min, end_min, row)
      left = start_min.clamp(0, DayGeometry::MINUTES)
      right = end_min.clamp(0, DayGeometry::MINUTES)
      x = DayGeometry.x(left)

      Pill.new(
        id: treatment.source_uid,
        x: x, width: (DayGeometry.x(right) - x).round(1),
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
    def when_text(treatment, start_min, end_min)
      from = start_min.clamp(0, DayGeometry::MINUTES)
      text =
        if open_ended?(treatment)
          "#{DayGeometry.clock(from)} onwards"
        else
          span(from, end_min)
        end
      start_min.negative? ? "#{text}, from yesterday" : text
    end

    def span(from, to)
      if meridiem(from) == meridiem(to)
        "#{clock_without_meridiem(from)} – #{DayGeometry.clock(to)}"
      else
        "#{DayGeometry.clock(from)} – #{DayGeometry.clock(to)}"
      end
    end

    def meridiem(minute) = (minute / 60) % 24 < 12 ? "am" : "pm"

    def clock_without_meridiem(minute) = DayGeometry.clock(minute).sub(/ [ap]m\z/, "")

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
      minutes = end_min.clamp(0, DayGeometry::MINUTES) - start_min.clamp(0, DayGeometry::MINUTES)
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
