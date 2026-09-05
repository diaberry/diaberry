require "test_helper"

# Every temp target, override and profile switch the diary already holds is
# filed as `kind: "other"` with the whole document in `raw`, because until this
# release there was no kind for it. One pass reads them again (SPEC §5.6).
class Diaberry::ReclassifyAdjustmentsTest < ActiveSupport::TestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @day = Date.new(2026, 8, 18)
    @midnight = @day.in_time_zone("UTC").beginning_of_day
  end

  # As the diary held it before the three kinds existed: the mapper's own
  # output for the same document, with `kind: "other"` and none of the five
  # columns filled.
  def as_it_was(name, minute:)
    document = JSON.parse(Rails.root.join("test/fixtures/files/adjustments/#{name}.json").read)
    { occurred_at: @midnight + minute.minutes, day: @day, kind: "other",
      label: document["eventType"], duration_min: document["duration"]&.to_f,
      source_uid: "old-#{minute}", raw: document }
  end

  test "the three kinds are recovered from the documents already stored" do
    Treatment.import([
      as_it_was("trio/temp_target", minute: 300),
      as_it_was("loop/override", minute: 600),
      as_it_was("aaps/profile_switch_temporary", minute: 900)
    ])
    assert_equal 3, Treatment.where(kind: "other").count

    assert_equal 3, Diaberry::ReclassifyAdjustments.run!

    assert_equal 0, Treatment.where(kind: "other").count
    target = Treatment.find_by(source_uid: "old-300")
    assert_equal "temp_target", target.kind
    assert_equal "Walk", target.label
    assert_in_delta 144.0, target.target_low, 0.0001

    override = Treatment.find_by(source_uid: "old-600")
    assert_equal "override", override.kind
    assert_in_delta 80.0, override.percentage, 0.0001
    assert_in_delta 120.0, override.target_high, 0.0001

    switch = Treatment.find_by(source_uid: "old-900")
    assert_equal "profile_switch", switch.kind
    assert_in_delta 60.0, switch.timeshift_min, 0.0001
  end

  test "a Trio override stored as thirty days becomes one with no end time" do
    Treatment.import([ as_it_was("trio/override_indefinite", minute: 1350) ])

    Diaberry::ReclassifyAdjustments.run!

    row = Treatment.sole
    assert_equal "override", row.kind
    assert row.indefinite?
    assert_nil row.duration_min
  end

  # The narrowness is the point: this pass is allowed to make an `other` row
  # into an adjustment and nothing else.
  test "an other row that is still other keeps every field it had" do
    Treatment.import([
      as_it_was("aaps/profile_switch_permanent", minute: 60),
      as_it_was("aaps/effective_profile_switch", minute: 120),
      as_it_was("aaps/running_mode_offline", minute: 180),
      { occurred_at: @midnight + 240.minutes, day: @day, kind: "other",
        label: "Sensor Start", source_uid: "old-240",
        raw: { "eventType" => "Sensor Start", "created_at" => "2026-08-18T04:00:00Z" } }
    ])
    before = Treatment.order(:occurred_at).map(&:attributes)

    assert_equal 0, Diaberry::ReclassifyAdjustments.run!

    assert_equal before, Treatment.order(:occurred_at).map(&:attributes)
  end

  test "nothing that already means something is touched" do
    Treatment.import([
      { occurred_at: @midnight + 455.minutes, day: @day, kind: "bolus", insulin: 6.0,
        label: "Meal Bolus", source_uid: "b455",
        # A document that would map to an override if this row were read again.
        raw: { "eventType" => "Exercise", "duration" => 30, "notes" => "Charging",
               "created_at" => "2026-08-18T07:35:00Z" } },
      { occurred_at: @midnight + 500.minutes, day: @day, kind: "note", source_uid: "n500",
        label: "Note", raw: { "eventType" => "Note", "originalProfileName" => "Weekend",
                              "created_at" => "2026-08-18T08:20:00Z" } }
    ])

    assert_equal 0, Diaberry::ReclassifyAdjustments.run!

    assert_equal "bolus", Treatment.find_by(source_uid: "b455").kind
    assert_equal "note", Treatment.find_by(source_uid: "n500").kind
  end

  test "a treatment with no document is left alone" do
    Treatment.import([ { occurred_at: @midnight, day: @day, kind: "other",
                         source_uid: "hand-made" } ])

    assert_equal 0, Diaberry::ReclassifyAdjustments.run!
    assert_equal "other", Treatment.sole.kind
  end

  test "a second run changes nothing" do
    Treatment.import([
      as_it_was("trio/temp_target", minute: 300),
      as_it_was("loop/override_indefinite", minute: 430),
      as_it_was("aaps/temp_target_activity", minute: 700)
    ])
    Diaberry::ReclassifyAdjustments.run!
    after_first = Treatment.order(:occurred_at).map(&:attributes)

    assert_equal 0, Diaberry::ReclassifyAdjustments.run!

    assert_equal after_first, Treatment.order(:occurred_at).map(&:attributes)
  end

  # ---- kit events, the same pass with its own list (SPEC §5.6) ----------

  def kit_as_it_was(name, minute:)
    document = JSON.parse(Rails.root.join("test/fixtures/files/kit/#{name}.json").read)
    { occurred_at: @midnight + minute.minutes, day: @day, kind: "other",
      label: document["eventType"], source_uid: "old-kit-#{minute}", raw: document }
  end

  test "site changes and sensor starts are recovered from the documents already stored" do
    Treatment.import([
      kit_as_it_was("trio/site_change", minute: 480),
      kit_as_it_was("loop/sensor_change", minute: 1300),
      kit_as_it_was("aaps/insulin_change", minute: 420)
    ])

    assert_equal 3, Diaberry::ReclassifyAdjustments.run!(kinds: Treatment::KIT_KINDS)

    assert_equal "site_change", Treatment.find_by(source_uid: "old-kit-480").kind
    assert_equal "sensor_start", Treatment.find_by(source_uid: "old-kit-1300").kind
    assert_equal "site_change", Treatment.find_by(source_uid: "old-kit-420").kind
    assert_equal "Insulin Change", Treatment.find_by(source_uid: "old-kit-420").label,
                 "the label is still what arrived"
  end

  # The two passes are deliberately separate: a run for one must not quietly
  # rewrite the other's rows.
  test "the adjustment pass leaves kit events alone, and the kit pass leaves adjustments" do
    Treatment.import([
      as_it_was("trio/temp_target", minute: 300),
      kit_as_it_was("trio/site_change", minute: 480)
    ])

    assert_equal 1, Diaberry::ReclassifyAdjustments.run!
    assert_equal "other", Treatment.find_by(source_uid: "old-kit-480").kind

    assert_equal 1, Diaberry::ReclassifyAdjustments.run!(kinds: Treatment::KIT_KINDS)
    assert_equal "site_change", Treatment.find_by(source_uid: "old-kit-480").kind
    assert_equal "temp_target", Treatment.find_by(source_uid: "old-300").kind
  end

  test "a second kit run changes nothing" do
    Treatment.import([ kit_as_it_was("aaps/sensor_insert", minute: 1170) ])
    Diaberry::ReclassifyAdjustments.run!(kinds: Treatment::KIT_KINDS)
    after_first = Treatment.order(:occurred_at).map(&:attributes)

    assert_equal 0, Diaberry::ReclassifyAdjustments.run!(kinds: Treatment::KIT_KINDS)

    assert_equal after_first, Treatment.order(:occurred_at).map(&:attributes)
  end

  test "day_stats are identical before and after a kit pass" do
    GlucoseReading.import((0...288).map { |i|
      { measured_at: @midnight + (i * 5).minutes, value_mgdl: 90 + (i % 40) * 4,
        day: @day, source_uid: "r#{i}" }
    })
    Treatment.import([
      { occurred_at: @midnight + 455.minutes, day: @day, kind: "bolus", insulin: 6.0,
        label: "Meal Bolus", source_uid: "b455" },
      kit_as_it_was("trio/site_change", minute: 480),
      kit_as_it_was("trio/sensor_start", minute: 1200)
    ])
    DayStat.recompute(@day, user: @user)
    before = DayStat.sole.attributes.except("updated_at")

    Diaberry::ReclassifyAdjustments.run!(kinds: Treatment::KIT_KINDS)
    DayStat.recompute(@day, user: @user)

    assert_equal before, DayStat.sole.attributes.except("updated_at")
  end

  # SPEC §11: nothing in day_stats reads these kinds, so a reclassified diary
  # summarises to exactly the same numbers.
  test "day_stats are identical before and after" do
    GlucoseReading.import((0...288).map { |i|
      { measured_at: @midnight + (i * 5).minutes, value_mgdl: 90 + (i % 40) * 4,
        day: @day, source_uid: "r#{i}" }
    })
    Treatment.import([
      { occurred_at: @midnight + 455.minutes, day: @day, kind: "bolus", insulin: 6.0,
        label: "Meal Bolus", source_uid: "b455" },
      as_it_was("trio/override", minute: 600),
      as_it_was("trio/temp_target", minute: 980)
    ])
    DayStat.recompute(@day, user: @user)
    before = DayStat.sole.attributes.except("updated_at")

    Diaberry::ReclassifyAdjustments.run!
    DayStat.recompute(@day, user: @user)

    assert_equal before, DayStat.sole.attributes.except("updated_at")
  end
end
