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

  # The Time machine reads only day totals, so years of them are enough to try
  # it on (SPEC §8.4.8).
  test "the time machine seed adds years behind the synthetic days and touches nothing else" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_time_machine")
    %w[dev:seed_synthetic dev:seed_time_machine].each { Rake::Task[it].reenable }

    with_env("DAYS" => "6", "YEARS" => "3", "QUIET" => "1", "TZ" => nil) do
      Rake::Task["dev:seed_synthetic"].invoke
      Current.user = User.sole_user
      synthetic = DayStat.order(:day).pluck(:day, :updated_at)
      readings = GlucoseReading.count

      Rake::Task["dev:seed_time_machine"].invoke

      assert_equal synthetic, DayStat.where(day: synthetic.first.first..).order(:day).pluck(:day, :updated_at)
      assert_equal readings, GlucoseReading.count
      assert_operator DayStat.minimum(:day), :<, Current.today - 1_000

      added = DayStat.count
      Rake::Task["dev:seed_time_machine"].reenable
      Rake::Task["dev:seed_time_machine"].invoke
      assert_equal added, DayStat.count, "a second run added days again"
    end

    months = TimeMachine::History.new.months
    tir = TimeMachine::Metric.all.first
    assert_equal 3, months.count { tir.value(it.tally).nil? }, "one three-month gap"
    assert_equal 1, months[1...-1].count { tir.days(it.tally) == 3 }, "one three-day month"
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
      row = Nightscout::Mapper.treatment(document, zones: Zones::Timeline.single("UTC"))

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

  # The Therapy tab is hand-kept, so the seed is the only thing that can fill
  # one — and a sheet with no timeline behind it is not the page (SPEC §8.11,
  # §10.5).
  # Every state the section can draw, so none of them has to be waited for
  # (SPEC §8.4.3).
  test "the seed leaves one experiment in progress, several days in" do
    run_seed("DAYS" => "14")
    Current.user = User.sole_user

    experiment = Experiment.kept.running.find_by(verdict: nil)

    assert_equal "splitting the dinner bolus 60/40", experiment.text
    assert experiment.note.present?, "so the open row has a Why line to show"
    assert_equal "evenings", experiment.window
    assert_equal 14, experiment.days
    assert_equal 6, experiment.progress, "part-way through, not on day one"
    assert_not experiment.ready?
    assert_operator experiment.ring_offset, :>, 0.0
    assert_operator experiment.ring_offset, :<, Experiment::RING_LENGTH
  end

  test "the seed writes one of every verdict, waiting to be read" do
    run_seed("DAYS" => "14")
    Current.user = User.sole_user

    waiting = Experiment.kept.running.with_verdict

    assert_equal Experiment::VERDICTS.sort, waiting.pluck(:verdict).sort
    waiting.each do |experiment|
      row = Patterns::ExperimentRow.new(experiment)
      assert row.badge.present?, "#{experiment.verdict} has no badge"
      assert row.line.present?, "#{experiment.verdict} has no line"
      assert_not_includes row.line, "translation missing"
    end
  end

  test "the seed writes one archived run and one stopped, so the history has both cases" do
    run_seed("DAYS" => "14")
    Current.user = User.sole_user

    assert_equal 1, Experiment.history.count
    assert_equal 1, Experiment.kept.closed.where(outcome: "stopped").count
    assert_equal 1, Experiment.kept.closed.count { it.outcome == "archived" },
                 "stopped early is not a result, so it is not in the history"
  end

  test "seeding twice does not stack up experiments" do
    run_seed("DAYS" => "2")
    before = Experiment.count
    run_seed("DAYS" => "2")

    assert_equal before, Experiment.count
    assert_operator before, :>, 1
  end

  test "the default seed writes a started Trio sheet with the demo timeline behind it" do
    run_seed("DAYS" => "2")

    user = User.sole_user
    Current.user = user
    assert_equal "trio", user.aid_app

    sheet = Therapy::Sheet.current(user)
    assert_equal "trio", sheet.aid_app
    assert sheet.started?
    assert_empty sheet.blank_keys, "a started sheet cannot leave a class-one row blank"
    assert_equal 5, sheet.presets.count

    entries = sheet.entries.to_a
    assert_equal 1, entries.count(&:origin?)
    assert_equal 7, entries.count { it.kind == "change" }
    assert entries.all? { it.setting_name.present? }
    # The delta is rendered from these two, never stored (SPEC §8.11.7).
    assert entries.reject(&:origin?).all? { it.old_value.present? && it.new_value.present? }
  end

  # §8.11.4's fiddliest rendering: the year hangs under a date only when it
  # differs from the day above it, so a seeded timeline has to cross one.
  test "the seeded timeline spans more than a year and crosses a year boundary" do
    run_seed("DAYS" => "2")

    user = User.sole_user
    Current.user = user
    sheet = Therapy::Sheet.current(user)
    dates = sheet.entries.map(&:changed_on)

    assert_operator (dates.max - dates.min).to_i, :>, 365
    assert_operator dates.map(&:year).uniq.length, :>, 1

    days = Therapy::Timeline.new(sheet, units: "mmol").days
    assert_operator days.count(&:show_year?), :>, 0
  end

  test "THERAPY=fresh seeds the first run instead, with nothing written down yet" do
    run_seed("DAYS" => "2", "THERAPY" => "fresh")

    Current.user = User.sole_user
    sheet = Therapy::Sheet.find_by!(aid_app: "trio")

    assert_not sheet.started?
    assert_empty sheet.entries
    assert_empty sheet.presets
    assert_equal Therapy::Tree.for("trio").class_one_rows.length, sheet.blank_keys.length
    assert_equal 12, sheet.blank_keys.length
  end

  test "AID seeds a different app, and the tab sheets that app's tree" do
    run_seed("DAYS" => "2", "AID" => "androidaps")

    user = User.sole_user
    Current.user = user
    assert_equal "androidaps", user.aid_app

    sheet = Therapy::Sheet.current(user)
    assert_equal "androidaps", sheet.aid_app
    assert sheet.started?
    assert_empty sheet.blank_keys
    assert_equal 0, sheet.presets.count, "AndroidAPS's temp targets are rows"
    assert_equal false, sheet.setting("general/simple").data, "the demo changes rows Simple Mode hides"
    assert_equal 6, sheet.entries.count { it.kind == "change" }
  end

  # Every app, without paying for a whole seed each time. The demo values and
  # the demo log have to agree: an entry says a setting arrived at a value, and
  # that is the value the sheet is standing on.
  test "every seeded entry ends at the value its row now holds" do
    User::AID_APPS.each do |app|
      sheet = Diaberry::SyntheticTherapy.fill(app, today: Date.new(2026, 9, 3))
      Current.user = User.sole_user || User.new(units: "mmol")
      settings = sheet.settings.index_by(&:key)

      assert sheet.started?, "#{app} seeded a sheet nobody started"
      assert_empty sheet.blank_keys, "#{app} left a class-one row blank"

      sheet.entries.reject(&:origin?).each do |entry|
        row = sheet.tree.row(entry.setting_key)
        assert row.present?, "#{app}: #{entry.setting_key} is not a row of its tree"
        assert_equal settings.fetch(entry.setting_key).data, entry.new_data,
                     "#{app}: #{entry.setting_name} ends somewhere the sheet does not"
        assert_not_equal entry.old_data, entry.new_data,
                         "#{app}: #{entry.setting_name} is not a change"
      end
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

  # `dev:reset` exists so the wizard is reachable again, and a table it forgets
  # is a table the wizard trips over: a claimed `UploadCredential` left behind
  # by the deleted account made the connect step raise "Diaberry holds one
  # upload password" (hit on a real reset). The list has to stay
  # complete as models are added, so this holds it against every model there
  # is rather than trusting it.
  test "dev:reset empties every table there is" do
    Rails.application.eager_load!
    all = ApplicationRecord.descendants.reject(&:abstract_class?)

    assert_empty all - Diaberry::DevReset::MODELS,
                 "dev:reset would leave these behind, and onboarding runs into them"
  end

  # Children before parents: foreign keys are enforced, so the order is not
  # decoration.
  test "dev:reset deletes a sheet's rows before the sheet, and the user last" do
    order = Diaberry::DevReset::MODELS
    assert_operator order.index(Therapy::Setting), :<, order.index(Therapy::Sheet)
    assert_operator order.index(DayTag), :<, order.index(Tag)
    assert_equal User, order.last
  end

  # A generated day is 1440 minutes long and the spring-forward day is 1380,
  # so its last hour belongs to the next date and would be filed under the
  # wrong one (SPEC §3.4).
  test "the seed files every row on the date it falls on, across a clock change" do
    create_user(timezone: "Europe/Oslo")
    travel_to Time.utc(2026, 3, 31, 12) do
      run_seed("DAYS" => "4")
    end

    zone = ActiveSupport::TimeZone["Europe/Oslo"]
    { GlucoseReading => :measured_at, Treatment => :occurred_at,
      OnBoardSample => :sampled_at }.each do |model, column|
      misfiled = model.pluck(column, :day).reject { |at, day| at.in_time_zone(zone).to_date == day }
      assert_empty misfiled, "#{model.name} rows filed under a date they do not fall on"
    end
    assert_operator GlucoseReading.on(Date.new(2026, 3, 29)).count, :<,
                    GlucoseReading.on(Date.new(2026, 3, 28)).count
  end

  # A trip changes only which clock each generated day is laid out on
  # (SPEC §3.23). A whole day in Tokyo is the same values in the same order as
  # the day at home was; had the option drawn a number, every value after it
  # would differ (the generator is pinned by checksum).
  test "TRIP= lays the trip's days out in its zone without drawing from the generator" do
    create_user(timezone: "Europe/Oslo")
    values = -> { GlucoseReading.order(:measured_at).group_by(&:day).transform_values { it.map(&:value_mgdl) } }

    travel_to Time.utc(2026, 8, 20, 12) do
      run_seed("DAYS" => "6")
      at_home = values.call
      run_seed("DAYS" => "6", "RESET" => "1", "TRIP" => "Tokyo:2026-08-16..2026-08-19")
      away = values.call

      [ Date.new(2026, 8, 17), Date.new(2026, 8, 18) ].each do |day|
        assert_equal at_home.fetch(day), away.fetch(day), "#{day} drew differently in Tokyo"
      end
      assert_equal Date.new(2026, 8, 17), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 16, 15)).day,
                   "15:00 UTC on the 16th is midnight into the 17th in Tokyo"
      assert_operator away.fetch(Date.new(2026, 8, 15)).length, :<, at_home.fetch(Date.new(2026, 8, 15)).length,
                      "the day of the flight east is seventeen hours long"
      assert Zones::Verify.new(user: User.sole_user).run.clean?
    end
  end

  private

  def run_seed(env)
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable

    with_env({ "QUIET" => "1", "TZ" => nil, "THERAPY" => nil, "AID" => nil, "TRIP" => nil, "RESET" => nil }.merge(env)) do
      Rake::Task["dev:seed_synthetic"].invoke
    end
  end
end
