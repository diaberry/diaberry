require "test_helper"

class Carbs::OnBoardTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  def midnight = DAY.in_time_zone("UTC").beginning_of_day

  def meal(minute, grams, kind: "carbs", insulin: nil)
    Treatment.new(occurred_at: midnight + minute.minutes, day: DAY, kind: kind,
                  carbs: grams, insulin: insulin, source_uid: "m#{minute}#{kind}")
  end

  test "a meal absorbs in a straight line across the window" do
    assert_in_delta 1.0, Carbs::OnBoard.remaining(0), 1e-9
    assert_in_delta 0.5, Carbs::OnBoard.remaining(90), 1e-9
    assert_equal 0.0, Carbs::OnBoard.remaining(Carbs::OnBoard::ABSORPTION_MIN)
  end

  test "a meal not yet eaten is not on board" do
    assert_equal 0.0, Carbs::OnBoard.remaining(-1)
  end

  test "grams add up and run out on time" do
    board = Carbs::OnBoard.new([ meal(480, 60.0), meal(480, 20.0) ], midnight: midnight)

    assert_in_delta 80.0, board.grams_at(480), 1e-9
    assert_in_delta 40.0, board.grams_at(570), 1e-9
    assert_equal 0.0, board.grams_at(660)
  end

  test "a meal from before midnight carries over" do
    board = Carbs::OnBoard.new([ meal(-60, 90.0) ], midnight: midnight)

    assert_in_delta 60.0, board.grams_at(0), 1e-9
    assert_equal 0.0, board.grams_at(120)
  end

  # The important one: most food is logged as a meal bolus, which is
  # `kind: "bolus"` with grams hanging off it (SPEC §5.6).
  test "carbs on a bolus count, not just rows filed as carbs" do
    board = Carbs::OnBoard.new([ meal(480, 45.0, kind: "bolus", insulin: 4.5) ],
                               midnight: midnight)

    assert board.any?
    assert_in_delta 45.0, board.grams_at(480), 1e-9
  end

  test "treatments carrying no carbs are not meals" do
    correction = Treatment.new(occurred_at: midnight + 480.minutes, day: DAY,
                               kind: "bolus", insulin: 2.0, source_uid: "x")

    refute Carbs::OnBoard.new([ correction ], midnight: midnight).any?
  end
end
