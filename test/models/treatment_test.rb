require "test_helper"

class TreatmentTest < ActiveSupport::TestCase
  setup do
    @day = Date.new(2026, 8, 18)
    @midnight = @day.in_time_zone("UTC").beginning_of_day
  end

  def row(kind:, minute: 600, **extra)
    { occurred_at: @midnight + minute.minutes, day: @day, kind: kind,
      source_uid: "t-#{kind}-#{minute}" }.merge(extra)
  end

  test "the three adjustment kinds are accepted and read back" do
    Treatment.import([
      row(kind: "temp_target", minute: 300, label: "Low treatment",
          target_low: 100.0, target_high: 100.0, duration_min: 60.0),
      row(kind: "override", minute: 600, label: "Charging",
          percentage: 130.0, duration_min: 240.0),
      row(kind: "profile_switch", minute: 900, label: "Weekend(120%,1h)",
          percentage: 120.0, timeshift_min: 60.0, duration_min: 120.0)
    ])

    assert_equal 3, Treatment.adjustments.count
    assert_equal %w[temp_target override profile_switch],
                 Treatment.adjustments.chronological.pluck(:kind)
    assert Treatment.find_by(kind: "temp_target").temporary_target?
    assert Treatment.find_by(kind: "override").adjustment?
    assert_equal 120.0, Treatment.find_by(kind: "profile_switch").percentage
  end

  # The kind column arrives by upsert, which skips validations, so the CHECK
  # constraint is the only thing standing between a typo and a diary full of
  # rows nothing draws (SPEC §3.5).
  test "the constraint still rejects a kind nobody has heard of" do
    assert_raises ActiveRecord::StatementInvalid do
      Treatment.import([ row(kind: "adjustment") ])
    end
  end

  test "a bolus is not an adjustment and an adjustment is not a bolus" do
    Treatment.import([ row(kind: "bolus", insulin: 6.0),
                       row(kind: "override", minute: 700, percentage: 80.0) ])

    assert Treatment.find_by(kind: "bolus").bolus?
    assert_not Treatment.find_by(kind: "bolus").adjustment?
    assert_not Treatment.find_by(kind: "override").bolus?
    assert_equal 1, Treatment.boluses.count
    assert_equal 1, Treatment.adjustments.count
  end

  # Every row in an upsert has to carry the same keys, so `import` pads the
  # ones a caller left out — and the pad has to know about the new columns or
  # a batch mixing a bolus with an override raises.
  test "import pads the adjustment columns on rows that do not carry them" do
    assert_nothing_raised do
      Treatment.import([ row(kind: "bolus", insulin: 6.0),
                         row(kind: "temp_target", minute: 700, target_low: 144.0,
                             target_high: 144.0, indefinite: true) ])
    end

    bolus = Treatment.find_by(kind: "bolus")
    assert_nil bolus.percentage
    assert_nil bolus.target_low
    assert_nil bolus.timeshift_min
    assert_not bolus.indefinite?
    assert Treatment.find_by(kind: "temp_target").indefinite?
  end

  test "ends_at is the run's end, and nil when no end time was ever set" do
    Treatment.import([
      row(kind: "override", minute: 600, duration_min: 90.0),
      row(kind: "override", minute: 1260, indefinite: true),
      row(kind: "override", minute: 300)
    ])

    finite = Treatment.find_by(source_uid: "t-override-600")
    assert_equal @midnight + 690.minutes, finite.ends_at

    assert_nil Treatment.find_by(source_uid: "t-override-1260").ends_at
    # No duration and not marked indefinite either: nothing to add, so nothing
    # is claimed.
    assert_nil Treatment.find_by(source_uid: "t-override-300").ends_at
  end
end
