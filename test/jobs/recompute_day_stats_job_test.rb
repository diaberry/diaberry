require "test_helper"

class RecomputeDayStatsJobTest < ActiveJob::TestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
  end

  def seed(day)
    midnight = day.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import([ { measured_at: midnight + 8.hours, value_mgdl: 120,
                              source_uid: "j-#{day}", day: day } ])
    DayStat.recompute(day, user: @user)
  end

  test "stale rows are recomputed to the new range, and the loop terminates" do
    days = (1..3).map { Date.new(2026, 8, it) }
    days.each { seed(it) }
    @user.update!(low_mgdl: 80.0, high_mgdl: 170.0)
    assert_equal 3, DayStat.stale_for(80.0, 170.0).count

    RecomputeDayStatsJob.perform_now

    assert_equal 0, DayStat.stale_for(80.0, 170.0).count
    assert_no_enqueued_jobs only: RecomputeDayStatsJob
  end

  test "hitting the batch cap re-enqueues instead of spinning" do
    days = (1..3).map { Date.new(2026, 8, it) }
    days.each { seed(it) }
    @user.update!(low_mgdl: 80.0, high_mgdl: 170.0)

    swap_const(:MAX_BATCHES, 1) do
      swap_const(:BATCH, 1) do
        RecomputeDayStatsJob.perform_now
      end
    end

    assert_enqueued_with(job: RecomputeDayStatsJob)
    assert_equal 2, DayStat.stale_for(80.0, 170.0).count, "one batch of one day was done"
  end

  private

  def swap_const(name, value)
    original = RecomputeDayStatsJob.const_get(name)
    silence_warnings { RecomputeDayStatsJob.const_set(name, value) }
    yield
  ensure
    silence_warnings { RecomputeDayStatsJob.const_set(name, original) }
  end
end
