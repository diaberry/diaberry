require "test_helper"

# One deliberate change, watched for a fixed run (SPEC §3.21, §8.4.3). The
# arithmetic is `Insights::Verdict`'s and tested there; this is about the run
# itself — when it is ready, what it reads, what it collides with, and that
# what a person is trying is not readable off the disk.
class ExperimentTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  TODAY = Date.new(2026, 8, 21)
  LOW = 70.0
  HIGH = 180.0

  setup do
    @user = create_user(timezone: "UTC", low_mgdl: LOW, high_mgdl: HIGH)
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def experiment(**overrides)
    Experiment.create!({ text: "lowering my overnight basal", window: "nights", days: 14,
                         started_on: TODAY, source: "manual" }.merge(overrides))
  end

  # A day whose watched hours all read `value`, and whose other hours read 120.
  # `covered` is the share of the day's readings that actually arrived.
  def plant(date, value, hours: 0...6, covered: 1.0)
    midnight = date.in_time_zone("UTC").beginning_of_day
    readings = (0...288).filter_map do |i|
      next if i >= (288 * covered)
      minute = i * 5
      [ midnight + minute.minutes, hours.cover?(minute / 60) ? value : 120 ]
    end
    DayStat.create!(day: date, readings_count: readings.length, expected_count: 288,
                    avg_mgdl: 120.0, sd_mgdl: 20.0, min_mgdl: 60, max_mgdl: 250,
                    pct_vlow: 0.0, pct_low: 0.0, pct_target: 100.0, pct_high: 0.0, pct_vhigh: 0.0,
                    sensor_pct: covered * 100, range_low_mgdl: LOW, range_high_mgdl: HIGH,
                    hourly: DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "UTC"))
  end

  # A whole run: `before` and `since` values for the watched hours.
  def plant_run(started_on:, days:, before:, since:, hours: 0...6, covered_since: 1.0)
    (1..days).each { plant(started_on - it, before, hours: hours) }
    (0...days).each { plant(started_on + it, since, hours: hours, covered: covered_since) }
  end

  # ---- dates and progress ------------------------------------------------

  test "the run ends the day after its last day" do
    run = experiment(started_on: TODAY - 13, days: 14)

    assert_equal TODAY + 1, run.end_on
  end

  test "a run is ready the day after it ends, and not before" do
    run = experiment(started_on: TODAY - 13, days: 14)

    assert_not run.ready?, "today is the fourteenth day: it is not over yet"

    travel 1.day
    assert run.ready?
  end

  test "progress starts at one and stops at the run's own length" do
    run = experiment(started_on: TODAY, days: 14)
    assert_equal 1, run.progress, "a run started today is on its first day, not its zeroth"

    travel 5.days
    assert_equal 6, run.progress

    travel 30.days
    assert_equal 14, run.progress, "it never reads past its own length"
  end

  test "the ring empties as the run fills" do
    run = experiment(started_on: TODAY, days: 14)
    assert_in_delta 128.3, run.ring_offset, 0.1

    travel 13.days
    assert_in_delta 0.0, run.ring_offset, 0.1
  end

  test "the next run length is the one after this, and there is none past three months" do
    assert_equal 14, experiment(days: 7).next_length
    assert_equal 30, experiment(days: 14).next_length
    assert_equal 90, experiment(days: 30).next_length
    assert_nil experiment(days: 90).next_length
  end

  # `started_on` does not move when a run is extended, so a length shorter than
  # the run's own age buys nothing: a fortnight's run whose answer sat unread
  # for a month came back as "Day 30 of 30" with an end date in the past, and
  # was `ready?` again the instant it was extended (user report: "when I press
  # testing for longer it says 30 days oout of 30").
  test "a length the run has already outlived is not offered as longer" do
    run = experiment(days: 14, started_on: TODAY - 40)

    assert_equal 90, run.next_length, "a month has already gone by"

    run.update!(days: run.next_length)
    assert_equal 41, run.progress
    assert_not run.ready?, "extending it must leave something left to watch"
  end

  test "nothing is offered where no length is left" do
    assert_nil experiment(days: 14, started_on: TODAY - 100).next_length
    assert_nil experiment(days: 30, started_on: TODAY - 91).next_length
  end

  # ---- what the run may be -----------------------------------------------

  test "a window the arithmetic has no hours for is refused" do
    assert_raises ActiveRecord::RecordInvalid do
      experiment(window: "teatime")
    end
  end

  test "a run length the form does not offer is refused" do
    assert_raises ActiveRecord::RecordInvalid do
      experiment(days: 21)
    end
  end

  test "the database refuses them too, not only the model" do
    assert_raises ActiveRecord::StatementInvalid do
      Experiment.insert!({ text: "x", window: "teatime", days: 14, started_on: TODAY,
                           state: "running", source: "manual",
                           created_at: Time.current, updated_at: Time.current })
    end
  end

  test "a run with nothing written in it is refused" do
    assert_raises ActiveRecord::RecordInvalid do
      experiment(text: "")
    end
  end

  # ---- the scopes --------------------------------------------------------

  test "a removed run is gone from kept, and still visible to a collision check" do
    removed = experiment(text: "one thing")
    removed.update!(deleted_at: Time.current)
    experiment(text: "another thing", started_on: TODAY - 3)

    assert_equal [ "another thing" ], Experiment.kept.pluck(:text)
    assert_equal 2, Experiment.count, "nothing is destroyed"
  end

  test "history is the archived runs that got an answer, newest first" do
    archived = experiment(text: "archived", started_on: TODAY - 30)
    archived.update!(state: "closed", outcome: "archived", verdict: "working",
                     decided_on: TODAY - 16)
    stopped = experiment(text: "stopped", started_on: TODAY - 40)
    stopped.update!(state: "closed", outcome: "stopped")
    unanswered = experiment(text: "closed with no answer", started_on: TODAY - 50)
    unanswered.update!(state: "closed", outcome: "archived")
    experiment(text: "still going")

    assert_equal [ "archived" ], Experiment.history.pluck(:text),
                 "stopped early is not a result, and neither is closed with no verdict"
  end

  # ---- deciding ----------------------------------------------------------

  test "a run that raised its nights reads as a result" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    plant_run(started_on: TODAY - 14, days: 14, before: 250, since: 120)

    result = run.decide!

    assert_equal :working, result.verdict
    assert_equal "working", run.reload.verdict
    assert_equal TODAY, run.decided_on
    assert_in_delta 0.0, run.verdict_data["before_pct"], 0.01
    assert_in_delta 100.0, run.verdict_data["since_pct"], 0.01
    assert_equal 14, run.verdict_data["since_days"]
  end

  test "a run that changed nothing reads as no difference" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    plant_run(started_on: TODAY - 14, days: 14, before: 120, since: 120)

    assert_equal :flat, run.decide!.verdict
  end

  test "a run that went the other way says so" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    plant_run(started_on: TODAY - 14, days: 14, before: 120, since: 250)

    assert_equal :other, run.decide!.verdict
  end

  test "a run watches only its own hours" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    # The change was to the afternoons; the nights did not move.
    plant_run(started_on: TODAY - 14, days: 14, before: 250, since: 120, hours: 11...17)

    assert_equal :flat, run.decide!.verdict, "the nights are what it was watching"
  end

  test "a run the sensor missed says so rather than guessing" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    # Nine of the fourteen days since only carry two hours of readings, so the
    # night window is under seventy per cent covered on them.
    (1..14).each { plant(TODAY - 14 - it, 250) }
    (0...14).each { plant(TODAY - 14 + it, 120, covered: it < 9 ? 0.08 : 1.0) }

    result = run.decide!

    assert_equal :unclear, result.verdict
    assert_equal :sensor, result.reason
    assert_equal 5, result.since_days
    assert_equal "sensor", run.reload.verdict_data["reason"]
  end

  test "a run reads one day_stats query and no readings at all" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    plant_run(started_on: TODAY - 14, days: 14, before: 250, since: 120)

    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] unless payload[:name].to_s.include?("SCHEMA")
    end
    run.decide!
    ActiveSupport::Notifications.unsubscribe(subscription)

    assert_equal 1, queries.grep(/FROM "day_stats"/).length, "twenty-eight days, one query"
    assert_empty queries.grep(/FROM "glucose_readings"/),
                 "an experiment never reads a reading (SPEC §11, rule 8)"
  end

  test "a day the vector was never computed for is a day the run cannot see" do
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    plant_run(started_on: TODAY - 14, days: 14, before: 250, since: 120)
    DayStat.where(day: (TODAY - 14)..(TODAY - 5)).update_all(hourly: nil)

    result = run.decide!

    assert_equal :unclear, result.verdict
    assert_equal :sensor, result.reason
  end

  # ---- collisions --------------------------------------------------------

  test "two changes exactly a week apart collide, and eight days apart do not" do
    first = experiment(started_on: TODAY, window: "nights")

    seven = experiment(started_on: TODAY + 7, window: "nights")
    assert_equal first.id, seven.collision&.id

    seven.update!(started_on: TODAY + 8)
    assert_nil seven.reload.collision
  end

  test "the whole day collides with every window" do
    whole = experiment(started_on: TODAY, window: "all")
    nights = experiment(started_on: TODAY + 2, window: "nights")

    assert_equal whole.id, nights.collision&.id
    assert_equal nights.id, whole.collision&.id
  end

  test "two windows that share no hours do not collide" do
    experiment(started_on: TODAY, window: "nights")
    mornings = experiment(started_on: TODAY + 2, window: "mornings")

    assert_nil mornings.collision
  end

  test "the nearest change wins the naming, and a tie goes to the older row" do
    far = experiment(started_on: TODAY - 5, window: "nights")
    near = experiment(started_on: TODAY - 1, window: "nights")
    subject = experiment(started_on: TODAY, window: "nights")

    assert_equal near.id, subject.collision.id

    tie_a = experiment(started_on: TODAY + 8, window: "nights")
    tie_b = experiment(started_on: TODAY + 12, window: "nights")
    between = Experiment.create!(text: "between", window: "nights", days: 14,
                                 started_on: TODAY + 10, source: "manual")

    assert_equal tie_a.id, between.collision.id, "equidistant: the lower id"
    assert_not_nil far
    assert_not_nil tie_b
  end

  test "a removed change is no longer a change to collide with" do
    removed = experiment(started_on: TODAY, window: "nights")
    removed.update!(deleted_at: Time.current)
    later = experiment(started_on: TODAY + 3, window: "nights")

    assert_nil later.collision
  end

  test "a stopped change still counts: it happened" do
    stopped = experiment(started_on: TODAY, window: "nights")
    stopped.update!(state: "closed", outcome: "stopped")
    later = experiment(started_on: TODAY + 3, window: "nights")

    assert_equal stopped.id, later.collision&.id
  end

  test "a collision makes the verdict say so instead of naming a cause" do
    other = experiment(text: "the other change", started_on: TODAY - 12, window: "nights")
    run = experiment(started_on: TODAY - 14, days: 14, window: "nights")
    plant_run(started_on: TODAY - 14, days: 14, before: 250, since: 120)

    result = run.decide!

    assert_equal :unclear, result.verdict
    assert_equal :collision, result.reason
    assert_equal other.id, run.reload.verdict_data["collided_with"]
  end

  # ---- backdating --------------------------------------------------------

  test "a change made in the past asks for its answer at once" do
    assert_enqueued_with job: ExperimentVerdictJob do
      experiment(started_on: TODAY - 20)
    end
  end

  test "a change made today waits for the nightly pass" do
    assert_no_enqueued_jobs only: ExperimentVerdictJob do
      experiment(started_on: TODAY)
    end
  end

  # ---- door two: a Therapy change (SPEC §8.11.3) -------------------------

  def sheet_with(app: "trio")
    Current.user.update!(aid_app: app)
    Diaberry::SyntheticTherapy.fill(app, started: true, today: TODAY)
  end

  def log_change(sheet, key, value, on: TODAY, reason: nil)
    Therapy::Change.record!(sheet: sheet, key: key, value: value, units: "mmol",
                            reason: reason, on: on)
  end

  test "monitoring a change watches the whole day for a fortnight" do
    sheet = sheet_with
    entry = log_change(sheet, "algo/asmax", "1.4", reason: "the nurse suggested it")

    run = Experiment.monitor!(entry, sheet: sheet, units: "mmol")

    assert_equal "all", run.window
    assert_equal 14, run.days
    assert_equal entry.changed_on, run.started_on
    assert_equal "therapy", run.source
    assert_equal [ entry.id ], run.therapy_change_ids
    assert_equal "the nurse suggested it", run.note
    assert_match(/\AAutosens Max → /, run.text)
  end

  test "a second change the same day joins the first" do
    sheet = sheet_with
    first = Experiment.monitor!(log_change(sheet, "algo/asmax", "1.4"), sheet: sheet)

    assert_no_difference "Experiment.count" do
      Experiment.monitor!(log_change(sheet, "algo/asmin", "0.8"), sheet: sheet)
    end

    first.reload
    assert_equal 2, first.therapy_change_ids.length
    assert first.bundled?
    assert_equal "Two settings changed on #{I18n.l(TODAY, format: '%-d %B')}", first.text
  end

  test "a third joins the same one, and the count keeps up" do
    sheet = sheet_with
    first = Experiment.monitor!(log_change(sheet, "algo/asmax", "1.4"), sheet: sheet)
    Experiment.monitor!(log_change(sheet, "algo/asmin", "0.8"), sheet: sheet)
    Experiment.monitor!(log_change(sheet, "algo/smbmin", "75"), sheet: sheet)

    assert_equal 1, Experiment.count
    assert_equal 3, first.reload.therapy_change_ids.length
    assert_match(/\AThree settings changed on /, first.text)
  end

  test "a change on another day is its own experiment" do
    sheet = sheet_with
    Experiment.monitor!(log_change(sheet, "algo/asmax", "1.4", on: TODAY - 1), sheet: sheet)

    assert_difference "Experiment.count", 1 do
      Experiment.monitor!(log_change(sheet, "algo/asmin", "0.8"), sheet: sheet)
    end
  end

  test "a run that was stopped does not collect today's changes" do
    sheet = sheet_with
    first = Experiment.monitor!(log_change(sheet, "algo/asmax", "1.4"), sheet: sheet)
    first.update!(state: "closed", outcome: "stopped")

    assert_difference "Experiment.count", 1 do
      Experiment.monitor!(log_change(sheet, "algo/asmin", "0.8"), sheet: sheet)
    end
  end

  test "a run started by hand on the same day is not a Therapy bundle" do
    sheet = sheet_with
    experiment(text: "a walk after dinner", source: "manual", started_on: TODAY)

    assert_difference "Experiment.count", 1 do
      Experiment.monitor!(log_change(sheet, "algo/asmax", "1.4"), sheet: sheet)
    end
  end

  test "a backdated change asks for its answer at once" do
    sheet = sheet_with

    assert_enqueued_with job: ExperimentVerdictJob do
      Experiment.monitor!(log_change(sheet, "algo/asmax", "1.4", on: TODAY - 21), sheet: sheet)
    end
  end

  # ---- encryption at rest (SPEC §6.3) ------------------------------------

  test "what a person is trying is not readable off the disk" do
    experiment(text: "lowering my overnight basal to 0.55",
               note: "the nurse suggested it at my last visit")

    dump = File.binread(ActiveRecord::Base.connection_db_config.database)

    assert_not_includes dump, "lowering my overnight basal to 0.55"
    assert_not_includes dump, "the nurse suggested it at my last visit"
    assert_equal "lowering my overnight basal to 0.55", Experiment.sole.text,
                 "and it still reads back through the model"
  end
end
