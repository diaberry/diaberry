require "test_helper"

# The nightly pass (SPEC §8.4.3, §10). What matters is what it leaves alone:
# a verdict is written once, so a run's answer cannot change under the person
# after they have read it.
class ExperimentVerdictJobTest < ActiveJob::TestCase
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
                         started_on: TODAY - 14, source: "manual" }.merge(overrides))
  end

  # A finished run whose nights improved, so it has an answer to find.
  def plant_finished_run(started_on: TODAY - 14, days: 14)
    (1..days).each { plant(started_on - it, 250) }
    (0...days).each { plant(started_on + it, 120) }
  end

  def plant(date, value)
    midnight = date.in_time_zone("UTC").beginning_of_day
    readings = (0...288).map do |i|
      minute = i * 5
      [ midnight + minute.minutes, minute < 360 ? value : 120 ]
    end
    DayStat.create!(day: date, readings_count: 288, expected_count: 288,
                    avg_mgdl: 120.0, sd_mgdl: 20.0, min_mgdl: 60, max_mgdl: 250,
                    pct_vlow: 0.0, pct_low: 0.0, pct_target: 100.0, pct_high: 0.0, pct_vhigh: 0.0,
                    sensor_pct: 100.0, range_low_mgdl: LOW, range_high_mgdl: HIGH,
                    hourly: DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "UTC"))
  end

  test "a finished run gets its answer" do
    run = experiment
    plant_finished_run

    ExperimentVerdictJob.perform_now

    assert_equal "working", run.reload.verdict
    assert_equal TODAY, run.decided_on
  end

  test "a run still going is left alone" do
    run = experiment(started_on: TODAY - 5)
    plant_finished_run(started_on: TODAY - 5)

    ExperimentVerdictJob.perform_now

    assert_nil run.reload.verdict, "no half-time verdicts"
  end

  test "a run that already has an answer keeps the one it has" do
    run = experiment
    plant_finished_run
    ExperimentVerdictJob.perform_now
    decided = run.reload.decided_on

    # The days change underneath it — a backfill, a range change — and the job
    # runs again.
    DayStat.where(day: (TODAY - 14)..TODAY).find_each { it.update!(hourly: nil) }
    travel 1.day
    ExperimentVerdictJob.perform_now

    assert_equal "working", run.reload.verdict
    assert_equal decided, run.decided_on, "written once, and read once means read for good"
  end

  test "running it twice does nothing the second time" do
    experiment
    plant_finished_run

    ExperimentVerdictJob.perform_now
    first = Experiment.sole.updated_at

    travel 1.minute
    ExperimentVerdictJob.perform_now

    assert_equal first, Experiment.sole.reload.updated_at
  end

  test "a stopped run is not answered" do
    run = experiment
    run.update!(state: "closed", outcome: "stopped")
    plant_finished_run

    ExperimentVerdictJob.perform_now

    assert_nil run.reload.verdict, "somebody who stopped watching asked for no answer"
  end

  test "a removed run is not answered" do
    run = experiment
    run.update!(deleted_at: Time.current)
    plant_finished_run

    ExperimentVerdictJob.perform_now

    assert_nil run.reload.verdict
  end

  test "with an id it answers that one and no other" do
    plant_finished_run
    mine = experiment
    theirs = experiment(text: "something else", started_on: TODAY - 30)

    ExperimentVerdictJob.perform_now(mine.id)

    assert_equal "working", mine.reload.verdict
    assert_nil theirs.reload.verdict
  end

  test "a change made in the past is answered without waiting for two in the morning" do
    plant_finished_run

    perform_enqueued_jobs do
      experiment(started_on: TODAY - 14)
    end

    assert_equal "working", Experiment.sole.verdict
  end

  test "a run whose days are simply not there yet says the sensor was off" do
    run = experiment

    ExperimentVerdictJob.perform_now

    assert_equal "unclear", run.reload.verdict
    assert_equal "sensor", run.verdict_data["reason"]
  end

  test "the job is on the low queue, behind anything a person is waiting for" do
    assert_equal "low", ExperimentVerdictJob.new.queue_name
  end

  test "it is in the recurring schedule, at two in the morning" do
    # `aliases: true`: the development block is a YAML merge of production's.
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)["production"]

    assert_equal "ExperimentVerdictJob", schedule.dig("experiment_verdicts", "class")
    assert_equal "low", schedule.dig("experiment_verdicts", "queue")
    assert_equal "every day at 2am", schedule.dig("experiment_verdicts", "schedule")
  end
end
