require "test_helper"

class Patterns::DayPartsTest < ActiveSupport::TestCase
  # The tiles under "Your day, in four parts" and the patterns above them
  # were once two definitions, 6/12/18 and 6/11/17, so a pattern could say
  # *mornings, 6 am to 11 am* beside a Morning tile that said 6 am to 12 pm.
  test "the tiles cover the same hours as the patterns, the experiments and the words" do
    patterns = Insights::Context::DAY_WINDOWS.map { [ it[:from], it[:to] ] }
    tiles = Patterns::DayParts::PARTS.map { [ it[:from], it[:to] ] }
    experiments = Experiment::WINDOWS.values_at("nights", "mornings", "afternoons", "evenings")
                                     .map { [ it[:hours].begin, it[:hours].end ] }

    assert_equal patterns, tiles
    assert_equal patterns, experiments
    assert_equal Patterns::DayParts::PARTS.length, Insights::Words::PLURAL.length
  end

  test "a reading belongs to the tile whose hours it falls in, at the edges too" do
    # One minute either side of each edge: six, eleven and five.
    readings = {
      6 * 60 - 1 => 60.0, 6 * 60 => 300.0, 11 * 60 - 1 => 300.0,
      11 * 60 => 120.0, 17 * 60 - 1 => 120.0, 17 * 60 => 60.0
    }.map { |minute, value| { minute: minute, value: value } }

    parts = Patterns::DayParts.new(readings, low: 70.0, high: 180.0).parts

    assert_equal [ 0, 0, 100, 0 ], parts.map(&:tir)
    assert_equal [ :low, :high, :target, :low ], parts.map(&:tone)
  end

  test "each tile says its own hours in the reader's clock" do
    Current.user = create_user(timezone: "UTC")

    assert_equal [ "12 am – 6 am", "6 am – 11 am", "11 am – 5 pm", "5 pm – 12 am" ],
                 Patterns::DayParts.new([], low: 70.0, high: 180.0).parts.map(&:hours)
  end
end
