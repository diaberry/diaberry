require "test_helper"

class Charts::BolusBarsTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  setup { @midnight = DAY.in_time_zone("UTC").beginning_of_day }

  def bolus(minute, units, kind: "bolus", label: "Meal Bolus")
    Treatment.new(occurred_at: @midnight + minute.minutes, day: DAY, kind: kind,
                  insulin: units, label: label)
  end

  def automated(minute, units)
    bolus(minute, units, kind: "smb", label: "SMB").tap { it.automatic = true }
  end

  def bars_for(treatments) = Charts::BolusBars.new(treatments, timezone: "UTC")

  test "a bar is centred on its dose's minute" do
    bar = bars_for([ bolus(455, 4.0) ]).bars.sole

    assert_in_delta Charts::DayGeometry.x(455), bar.x + bar.width / 2.0, 0.05
    assert_equal Charts::BolusBars::BAR_WIDTH, bar.width
    assert_equal 455, bar.minute
  end

  test "heights are proportional to the day's largest dose" do
    bars = bars_for([ bolus(100, 8.0), bolus(200, 4.0) ]).bars

    assert_equal 8.0, bars_for([ bolus(100, 8.0) ]).scale
    assert_in_delta Charts::BolusBars::FULL_HEIGHT, bars.first.height, 0.05
    assert_in_delta Charts::BolusBars::FULL_HEIGHT / 2, bars.second.height, 0.1
  end

  test "the scale never drops below 2.5 units, so one small dose stays small" do
    bars = bars_for([ bolus(100, 0.5) ])

    assert_equal 2.5, bars.scale
    assert_in_delta Charts::BolusBars::FULL_HEIGHT * 0.2, bars.bars.sole.height, 0.1
  end

  test "a tiny dose still draws something visible" do
    bar = bars_for([ bolus(100, 0.01) ]).bars.sole

    assert_equal Charts::BolusBars::MIN_HEIGHT, bar.height
  end

  test "bars sit on the baseline" do
    bars_for([ bolus(100, 3.0), bolus(200, 6.0) ]).bars.each do |bar|
      assert_in_delta Charts::BolusBars::BASELINE, bar.y + bar.height, 0.05
    end
  end

  # An AID system emits dozens of micro-boluses a day. They are real insulin, so
  # they are drawn — thin and pale, and counted separately from meal doses.
  test "automated micro-boluses are drawn thinner and counted apart" do
    subject = bars_for([ bolus(100, 4.0), automated(105, 0.2), automated(200, 0.3) ])

    assert_equal 1, subject.count
    assert_equal 2, subject.automated_count
    assert_in_delta 0.5, subject.automated_units, 0.0001
    assert_equal 3, subject.bars.length

    manual = subject.bars.reject(&:automatic?).sole
    auto = subject.bars.select(&:automatic?)
    assert_equal Charts::BolusBars::BAR_WIDTH, manual.width
    assert_equal [ Charts::BolusBars::AUTO_BAR_WIDTH ] * 2, auto.map(&:width)
    assert_equal Charts::BolusBars::MANUAL_FILL, manual.fill
    assert_equal Charts::BolusBars::AUTO_FILL, auto.first.fill
  end

  test "automated doses are drawn under the manual ones, not over them" do
    subject = bars_for([ bolus(100, 4.0), automated(100, 0.2) ])

    assert_not subject.bars.first.automatic?.!, "automated bars come first so manual ones sit on top"
    assert subject.bars.first.automatic?
    assert_not subject.bars.last.automatic?
  end

  test "the scale follows the manual doses, which are what the chart is about" do
    subject = bars_for([ bolus(100, 4.0), automated(200, 0.2) ])

    assert_equal 4.0, subject.scale
  end

  # The note is one number: every unit that went in. A count of doses is a fact
  # about the pump rather than about the day, and on an AID the automated ones
  # make it a number nobody could act on (SPEC §8.3.2).
  test "automated insulin is part of the total, not a clause of its own" do
    subject = bars_for([ bolus(100, 4.0), automated(200, 0.25), automated(300, 0.35) ])

    assert_equal "4.6 U", subject.note
  end

  test "a day of nothing but automated delivery still says what happened" do
    subject = bars_for([ automated(100, 0.24) ])

    assert_equal "0.2 U", subject.note
    assert subject.any?
  end

  test "carbs and temp basals are not boluses" do
    subject = bars_for([
      Treatment.new(occurred_at: @midnight, day: DAY, kind: "carbs", carbs: 40.0),
      Treatment.new(occurred_at: @midnight, day: DAY, kind: "temp_basal", rate: 1.0, duration_min: 30.0)
    ])

    assert_not subject.any?
    assert_equal "no boluses", subject.note
  end

  test "the note totals the units" do
    assert_equal "4.0 U", bars_for([ bolus(100, 4.0) ]).note
    assert_equal "10.5 U", bars_for([ bolus(100, 4.0), bolus(200, 6.5) ]).note
  end

  test "the axis is labelled with the scale and zero" do
    labels = bars_for([ bolus(100, 6.0) ]).axis_labels

    assert_equal [ "6.0", "0" ], labels.map { it[:label] }
    # the top label sits where a full-height bar reaches
    assert_equal Charts::BolusBars::BASELINE - Charts::BolusBars::FULL_HEIGHT, labels.first[:y]
  end

  test "doses arrive in time order however they were stored" do
    subject = bars_for([ bolus(800, 2.0), bolus(100, 3.0) ])

    assert_equal [ 100, 800 ], subject.bars.map(&:minute)
  end

  test "the note is the total, with so far on today" do
    bars = bars_for([ bolus(480, 6.0), automated(720, 4.5) ])

    assert_equal "10.5 U", bars.note
    assert_equal "10.5 U so far", bars.note(today: true)

    assert_equal "no boluses", bars_for([]).note
  end

  test "the bars scale to every dose, automated included" do
    bars = bars_for([ bolus(480, 2.0), automated(720, 9.0) ])

    assert_in_delta 9.0, bars.scale, 0.001
    tall = bars.bars.max_by(&:height)
    assert tall.automatic?, "the largest dose sets the scale whoever gave it"
  end
end
