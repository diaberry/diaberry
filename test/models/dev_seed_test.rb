require "test_helper"

# The synthetic seed is what makes every screen developable without a live
# Nightscout, so it is worth a test of its own (SPEC §10.5).
class DevSeedTest < ActiveSupport::TestCase
  test "the seed task fills whole days and the aggregates agree with the rows" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable

    with_env("DAYS" => "6", "QUIET" => "1", "TZ" => nil) do
      Rake::Task["dev:seed_synthetic"].invoke
    end

    user = User.sole_user
    assert user.present?
    Current.user = user

    assert_equal 6, DayStat.count
    assert_operator GlucoseReading.count, :>, 1_000
    assert BasalProfile.exists?
    assert_equal 6, Tag.count

    # The fourth daily chart needs the loop's samples or it does not draw, so
    # the seed writes those too (SPEC §10.5).
    assert_operator OnBoardSample.count, :>, 1_000
    assert_operator OnBoardSample.where(iob: ...0).count, :>, 0,
                    "a seeded day has to go into insulin debt or the lane's hardest case is untested"

    # Yesterday is a complete day: its aggregate must match a fresh count.
    day = Current.today - 1
    stat = DayStat.find_by!(day: day)
    values = GlucoseReading.on(day).pluck(:value_mgdl)
    expected = Glucose::Stats.new(values, low: user.low_mgdl, high: user.high_mgdl)

    assert_equal values.length, stat.readings_count
    assert_in_delta expected.average_mgdl, stat.avg_mgdl, 0.0001
    assert_in_delta expected.pct(:target), stat.pct_target, 0.0001
    assert_in_delta 100.0, stat.bucket_percentages.values.sum, 0.0001
    assert_operator stat.bolus_units, :>, 0
    assert_operator stat.basal_units, :>, 0
    assert_operator stat.sensor_pct, :>, 70
  end

  test "the same day always generates the same readings" do
    day = Date.new(2026, 8, 18)
    first = Diaberry::SyntheticDay.new(day)
    second = Diaberry::SyntheticDay.new(day)

    assert_equal first.readings.map(&:mmol), second.readings.map(&:mmol)
    assert_equal first.on_board.map(&:iob), second.on_board.map(&:iob)
    assert_equal first.kind, second.kind
  end

  # The generated samples exist to give the lane every case it has to draw
  # (SPEC §10.5). They are a fixture, not a model: nothing in app/ works out
  # what is on board.
  test "a rocky day carries a silence, and some day goes into insulin debt" do
    rocky = Diaberry::SyntheticDay.new(Date.new(2026, 8, 18), kind: "rocky")
    minutes = rocky.on_board.map(&:minute)
    gaps = minutes.each_cons(2).map { |a, b| b - a }

    # Wider than the lane will draw across, which is the whole point of it.
    assert_operator gaps.max, :>, Charts::OnBoardLane::GAP_MIN,
                    "a rocky day is missing the silence that exercises the gap rendering"
    assert_operator rocky.on_board.count { it.iob.negative? }, :>, 0
    assert_operator rocky.on_board.count { it.basal_iob.negative? }, :>, 0
  end

  test "every archetype reports what was on board across the whole day" do
    Diaberry::SyntheticDay::KINDS.uniq.each do |kind|
      day = Diaberry::SyntheticDay.new(Date.new(2026, 8, 18), kind: kind)

      assert_operator day.on_board.length, :>, 200, "#{kind} produced too few samples"
      assert day.on_board.all? { it.cob >= 0 }, "#{kind} produced negative grams"
    end
  end

  test "readings stay inside believable glucose bounds" do
    Diaberry::SyntheticDay::KINDS.uniq.each do |kind|
      day = Diaberry::SyntheticDay.new(Date.new(2026, 8, 18), kind: kind)
      values = day.readings.map(&:mmol)

      assert_operator values.min, :>=, 2.3, "#{kind} dipped below the sensor floor"
      assert_operator values.max, :<=, 19.5, "#{kind} climbed above the sensor ceiling"
      assert_operator values.length, :>, 200, "#{kind} produced too few readings"
    end
  end
end
