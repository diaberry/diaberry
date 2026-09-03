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

    # The lane needs adjustments or there is nothing to develop against
    # (SPEC §8.3.5, §10.5). Six days is enough for all three kinds because the
    # archetypes cycle every eight and the profile switch lands every seventh.
    assert_operator Treatment.adjustments.count, :>, 0
    assert Treatment.adjustments.all? { it.label.present? }
  end

  # Every case the lane and its hover card have to draw, over a stretch long
  # enough to see all of them (SPEC §8.3.5).
  test "the seeded adjustments cover all three kinds, both clipped ends, and an empty day" do
    days = (0..27).map { Diaberry::SyntheticDay.new(Date.new(2026, 8, 1) + it) }
    all = days.flat_map(&:adjustments)

    assert_equal Treatment::ADJUSTMENT_KINDS.to_set, all.map(&:kind).to_set

    assert all.any? { it.minute.negative? },
           "no run comes in from the day before, so the clip at midnight is untested"
    assert all.any? { it.indefinite && it.duration_min.nil? },
           "no run is open-ended, so the Ends row and the clip at 1440 are untested"
    assert days.any? { it.adjustments.empty? },
           "every day has a lane, so the empty state is untested"

    # Trio's thinnest card and Loop's richest, both developable.
    assert all.any? { it.percentage.nil? && it.target_low.nil? }
    assert all.any? { it.percentage.present? && it.target_low != it.target_high }
    assert all.any? { it.timeshift_min.present? }
  end

  # The document is the shape the app it came from actually uploads, so a
  # seeded row and a real one are the same row — which means the mapper reads
  # a seeded document back to exactly the row the seed wrote.
  test "a seeded adjustment maps back to itself through the mapper" do
    at = Time.utc(2026, 8, 5, 12)

    (0..27).flat_map { Diaberry::SyntheticDay.new(Date.new(2026, 8, 1) + it).adjustments }
           .each do |adjustment|
      document = adjustment.document.merge("created_at" => at.iso8601(3))
      row = Nightscout::Mapper.treatment(document, timezone: "UTC")

      assert_equal adjustment.kind, row[:kind], adjustment.label
      assert_equal adjustment.label, row[:label]
      assert_equal adjustment.indefinite, row[:indefinite]
      %i[duration_min percentage target_low target_high timeshift_min].each do |field|
        message = "#{adjustment.label} disagrees on #{field}"
        if adjustment[field].nil?
          assert_nil row[field], message
        else
          assert_equal adjustment[field], row[field], message
        end
      end
    end
  end

  test "the seeded adjustments import, and a run in from yesterday lands on yesterday" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable

    with_env("DAYS" => "30", "QUIET" => "1", "TZ" => "UTC") do
      Rake::Task["dev:seed_synthetic"].invoke
    end

    rows = Treatment.adjustments.to_a
    assert_operator rows.length, :>, 5
    assert_equal Treatment::ADJUSTMENT_KINDS.to_set, rows.map(&:kind).to_set
    assert_operator rows.count(&:indefinite?), :>, 0

    # The Sleep override starts at 22:30 the evening before, so its row is
    # filed on that evening's date and the lane reads it as yesterday's.
    overnight = rows.select { it.label == "Sleep" }
    assert_operator overnight.length, :>, 0
    overnight.each do |row|
      local = row.occurred_at.in_time_zone("UTC")
      assert_equal [ 22, 30 ], [ local.hour, local.min ]
      assert_equal local.to_date, row.day
    end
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
