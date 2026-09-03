require "test_helper"

# The thin row of dashed pills under the glucose plot, and every word on the
# card that explains one (SPEC §8.3.5).
class Charts::AdjustmentLaneTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  setup do
    @user = create_user(timezone: "UTC", units: "mmol")
    Current.user = @user
    @midnight = DAY.in_time_zone("UTC").beginning_of_day
  end

  # Rows built by hand rather than through the mapper: this is geometry and
  # copy, and the mapper has its own tests.
  def adjustment(kind: "override", minute: 600, duration: 120, label: "Charging",
                 day: DAY, **extra)
    Treatment.new({ occurred_at: @midnight + minute.minutes, day: day, kind: kind,
                    label: label, duration_min: duration&.to_f, indefinite: false,
                    source_uid: "a-#{minute}-#{label}", updated_at: @midnight }.merge(extra))
  end

  def lane(*rows, units: "mmol")
    Charts::AdjustmentLane.new(DAY, timezone: "UTC", rows: rows.flatten, units: units)
  end

  # ---- the target band that follows the lane (SPEC §8.3.5) -------------

  test "a run carrying a target is handed to the band, clipped to the day" do
    runs = lane(
      adjustment(kind: "temp_target", minute: 600, duration: 60, label: "Walk",
                 target_low: 144.0, target_high: 144.0)
    ).target_runs

    assert_equal [ 600, 660, 144.0 ], runs.sole.to_h.values_at(:start_min, :end_min, :target_mgdl)
  end

  test "a run with no target of its own leaves the band alone" do
    runs = lane(
      adjustment(kind: "profile_switch", minute: 600, duration: 60, label: "Weekend",
                 percentage: 80.0)
    ).target_runs

    assert_empty runs, "a percentage the loop was given is not a target it was given"
  end

  test "the high end of a range is the one the band follows" do
    runs = lane(
      adjustment(kind: "override", minute: 600, duration: 60, label: "Sleep",
                 target_low: 100.0, target_high: 120.0)
    ).target_runs

    assert_equal 120.0, runs.sole.target_mgdl
  end

  test "a run in from yesterday hands the band a start of zero" do
    runs = lane(
      adjustment(kind: "temp_target", minute: -60, duration: 120, label: "Walk",
                 day: DAY - 1, target_low: 144.0, target_high: 144.0)
    ).target_runs

    assert_equal 0, runs.sole.start_min
    assert_equal 60, runs.sole.end_min
  end

  # ---- geometry --------------------------------------------------------

  test "a pill spans the hours it ran, on the plot's own x scale" do
    pill = lane(adjustment(minute: 600, duration: 240)).pills.sole

    assert_equal Charts::DayGeometry.x(600), pill.x
    assert_in_delta Charts::DayGeometry.x(840) - Charts::DayGeometry.x(600), pill.width, 0.1
    assert_equal 0, pill.row
    assert_equal 0, pill.y
    assert_equal 10, pill.height
    assert_equal 5.0, pill.rx
  end

  test "overlapping runs stack into rows and a touching one does not" do
    pills = lane(
      adjustment(minute: 600, duration: 240, label: "Charging"),
      adjustment(minute: 660, duration: 60, label: "Walk", kind: "temp_target"),
      adjustment(minute: 700, duration: 30, label: "Gym", kind: "temp_target"),
      # Starts where the first one ended, so it belongs on the first row.
      adjustment(minute: 840, duration: 60, label: "Cruise")
    ).pills.index_by(&:name)

    assert_equal 0, pills["Charging"].row
    assert_equal 1, pills["Walk"].row
    assert_equal 2, pills["Gym"].row
    assert_equal 0, pills["Cruise"].row
    assert_equal 30, pills["Gym"].y
  end

  test "the lane is as tall as the rows it needs" do
    assert_equal 15, lane(adjustment).height
    assert_equal 1, lane(adjustment).row_count

    two = lane(adjustment(minute: 600, duration: 240),
               adjustment(minute: 660, duration: 60, label: "Walk"))
    assert_equal 2, two.row_count
    assert_equal 30, two.height
  end

  test "a run in from yesterday is clipped to the left edge" do
    yesterday = adjustment(minute: -90, duration: 450, label: "Sleep", day: DAY - 1)
    pill = lane(yesterday).pills.sole

    assert_equal Charts::DayGeometry::GUTTER, pill.x
    assert_equal 0, pill.start_min
    assert_equal 360, pill.end_min
  end

  test "a run with no end time reaches the right edge" do
    pill = lane(adjustment(minute: 1260, duration: nil, indefinite: true,
                           label: "Cruise")).pills.sole

    assert_equal Charts::DayGeometry::WIDTH, (pill.x + pill.width).round
    assert_equal Charts::DayGeometry::MINUTES, pill.end_min
  end

  # Yesterday is read for the runs that cross midnight, not for its own.
  test "a run that finished before midnight draws nothing" do
    finished = adjustment(minute: -300, duration: 60, label: "Gym", day: DAY - 1)

    assert_not lane(finished).any?
    assert_empty lane(finished).pills
  end

  # AndroidAPS cancels a temp target by patching its duration down to the
  # minutes that actually ran, which can be none.
  test "a run with no length at all draws nothing" do
    assert_not lane(adjustment(minute: 600, duration: 0)).any?
  end

  test "no adjustments means no lane" do
    empty = lane

    assert_not empty.any?
    assert_empty empty.pills
    assert_empty empty.samples
    assert_nil empty.label_at(600)
  end

  # ---- the card's copy (Timeline.md §3) --------------------------------

  test "a time range shares one meridiem and uses an en dash" do
    pill = lane(adjustment(minute: 1040, duration: 90)).pills.sole

    assert_equal "5:20 – 6:50 pm", pill.when_text
  end

  test "a range across noon or midnight prints both meridiems" do
    morning = lane(adjustment(minute: 660, duration: 120)).pills.sole
    assert_equal "11:00 am – 1:00 pm", morning.when_text

    overnight = lane(adjustment(minute: 1350, duration: 120)).pills.sole
    assert_equal "10:30 pm – 12:30 am", overnight.when_text
  end

  test "a run with no end time reads onwards" do
    pill = lane(adjustment(minute: 800, duration: nil, indefinite: true)).pills.sole

    assert_equal "1:20 pm onwards", pill.when_text
  end

  test "a run that began the day before says so" do
    pill = lane(adjustment(minute: -90, duration: 450, label: "Sleep",
                           day: DAY - 1)).pills.sole

    assert_equal "12:00 – 6:00 am, from yesterday", pill.when_text
  end

  test "duration reads in hours and minutes, never decimal hours" do
    assert_equal "1h 30m", rows_for(adjustment(duration: 90))["Duration"]
    assert_equal "2h", rows_for(adjustment(duration: 120))["Duration"]
    assert_equal "45m", rows_for(adjustment(duration: 45))["Duration"]
  end

  # ---- which rows each family carries (D15) ----------------------------

  # Trio's override is the thin one: a name and a duration and nothing else.
  test "a Trio override carries a duration and no numbers" do
    pill = lane(adjustment(minute: 600, duration: 240, label: "Charging")).pills.sole

    assert_equal "Adjustment", pill.family_label
    assert_equal "Charging", pill.name
    assert_equal [ [ "Duration", "4h" ] ], pill.rows
    assert_not pill.ends_row?
  end

  test "a Loop override carries duration, insulin and a target range" do
    pill = lane(adjustment(minute: 1320, duration: 90, label: "🌙 Sleep",
                           percentage: 80.0, target_low: 100.0,
                           target_high: 120.0)).pills.sole

    assert_equal "Adjustment", pill.family_label
    assert_equal "🌙 Sleep", pill.name
    assert_equal [ [ "Duration", "1h 30m" ],
                   [ "Insulin", "80% of usual" ],
                   [ "Target", "5.5–6.7 mmol/L" ] ], pill.rows
  end

  test "a temporary target leads with the target and adds insulin only if it scales" do
    plain = lane(adjustment(kind: "temp_target", minute: 1020, duration: 60,
                            label: "Walk", target_low: 144.0,
                            target_high: 144.0)).pills.sole

    assert_equal "Temporary target", plain.family_label
    assert_equal [ [ "Duration", "1h" ], [ "Target", "8.0 mmol/L" ] ], plain.rows

    scaling = lane(adjustment(kind: "temp_target", minute: 1020, duration: 60,
                              label: "Walk", target_low: 144.0, target_high: 144.0,
                              percentage: 70.0)).pills.sole

    assert_equal [ [ "Duration", "1h" ], [ "Target", "8.0 mmol/L" ],
                   [ "Insulin", "70% of usual" ] ], scaling.rows
  end

  test "a profile switch carries insulin and a time shift" do
    pill = lane(adjustment(kind: "profile_switch", minute: 480, duration: 180,
                           label: "Weekend(120%,1h)", percentage: 120.0,
                           timeshift_min: 60.0)).pills.sole

    assert_equal "Adjustment", pill.family_label
    assert_equal "Weekend(120%,1h)", pill.name
    assert_equal [ [ "Duration", "3h" ], [ "Insulin", "120% of usual" ],
                   [ "Time shift", "1h" ] ], pill.rows
  end

  test "a time shift backwards keeps its sign" do
    rows = rows_for(adjustment(kind: "profile_switch", percentage: 100.0,
                               timeshift_min: -90.0))

    assert_equal "−1h 30m", rows["Time shift"]
  end

  test "a profile switch that shifts nothing has no time shift row" do
    rows = rows_for(adjustment(kind: "profile_switch", percentage: 120.0,
                               timeshift_min: 0.0))

    assert_not rows.key?("Time shift")
  end

  # A run with no end time has no duration to state, so it says what it does
  # know instead — the one dash in the UI, and the design's own string.
  test "a run with no end time trades its duration for an Ends row" do
    pill = lane(adjustment(minute: 1260, duration: nil, indefinite: true,
                           label: "Cruise", percentage: 90.0)).pills.sole

    assert pill.ends_row?
    assert_equal [ [ "Insulin", "90% of usual" ],
                   [ "Ends", "no end time set" ] ], pill.rows
  end

  # ---- units -----------------------------------------------------------

  test "targets are formatted in the reader's own unit" do
    row = adjustment(kind: "temp_target", label: "Walk", target_low: 144.0,
                     target_high: 144.0)

    assert_equal "8.0 mmol/L", rows_for(row)["Target"]
    assert_equal "144 mg/dL", rows_for(row, units: "mgdl")["Target"]
  end

  test "a range whose ends round to one number is not drawn as a range" do
    # 99 and 100 mg/dL are both 5.5 mmol/L; a "5.5–5.5" range is not one.
    row = adjustment(percentage: 80.0, target_low: 99.0, target_high: 100.0)

    assert_equal "5.5 mmol/L", rows_for(row)["Target"]
    assert_equal "99–100 mg/dL", rows_for(row, units: "mgdl")["Target"]
  end

  # ---- the scrub bar and the etag --------------------------------------

  test "samples say what ran between which minutes" do
    subject = lane(adjustment(minute: 600, duration: 240, label: "Charging"),
                   adjustment(minute: 1260, duration: nil, indefinite: true,
                              label: "Cruise"))

    assert_equal [ [ 600, 840, "Charging" ], [ 1260, 1440, "Cruise" ] ], subject.samples
  end

  test "the label at a minute is the last adjustment to have started" do
    subject = lane(adjustment(minute: 600, duration: 240, label: "Charging"),
                   adjustment(minute: 660, duration: 60, label: "Walk",
                              kind: "temp_target"))

    assert_nil subject.label_at(599)
    assert_equal "Charging", subject.label_at(600)
    assert_equal "Walk", subject.label_at(700), "the newer one is the one in force"
    assert_equal "Charging", subject.label_at(760)
    assert_nil subject.label_at(840), "the run has ended by the minute it ends on"
  end

  test "the etag moves when an adjustment lands or changes and not otherwise" do
    one = adjustment(minute: 600, duration: 240)
    assert_equal lane(one).etag, lane(one).etag

    later = adjustment(minute: 600, duration: 240, updated_at: @midnight + 1.hour)
    assert_not_equal lane(one).etag, lane(later).etag

    assert_not_equal lane(one).etag, lane(one, adjustment(minute: 60, label: "Walk")).etag
  end

  # ---- what it reads (SPEC §11) ----------------------------------------

  test "it reads yesterday, today, and the one standing adjustment before them" do
    Treatment.import([
      { occurred_at: @midnight + 600.minutes, day: DAY, kind: "override",
        label: "Charging", duration_min: 240.0, source_uid: "today" },
      { occurred_at: @midnight - 90.minutes, day: DAY - 1, kind: "override",
        label: "Sleep", duration_min: 450.0, source_uid: "yesterday" },
      # Superseded: an older standing run, which none of the three apps can
      # have left running alongside the newer one.
      { occurred_at: @midnight - 20.days, day: DAY - 20, kind: "override",
        label: "Old cruise", indefinite: true, source_uid: "old-standing" },
      { occurred_at: @midnight - 9.days, day: DAY - 9, kind: "override",
        label: "Cruise", indefinite: true, source_uid: "standing" },
      # Out of reach: further back than a standing run is believed.
      { occurred_at: @midnight - 40.days, day: DAY - 40, kind: "override",
        label: "Ancient", indefinite: true, source_uid: "ancient" },
      # A finite run from the week before is nothing to do with this day.
      { occurred_at: @midnight - 5.days, day: DAY - 5, kind: "temp_target",
        label: "Gym", duration_min: 60.0, source_uid: "last-week" },
      # And a bolus is not an adjustment.
      { occurred_at: @midnight + 455.minutes, day: DAY, kind: "bolus",
        insulin: 6.0, label: "Meal Bolus", source_uid: "b455" }
    ])

    subject = Charts::AdjustmentLane.new(DAY, timezone: "UTC", units: "mmol")

    # In start order: the standing run began first, then last night's, then
    # this morning's. Everything else on the table is out of reach or not an
    # adjustment at all.
    assert_equal %w[Cruise Sleep Charging], subject.pills.map(&:name)
  end

  test "a standing adjustment that begins after this day is not drawn on it" do
    Treatment.import([
      { occurred_at: @midnight + 2.days, day: DAY + 2, kind: "override",
        label: "Future cruise", indefinite: true, source_uid: "future" }
    ])

    assert_not Charts::AdjustmentLane.new(DAY, timezone: "UTC", units: "mmol").any?
  end

  private

  def rows_for(treatment, units: "mmol")
    lane(treatment, units: units).pills.sole.rows.to_h
  end
end
