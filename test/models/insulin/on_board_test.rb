require "test_helper"

class Insulin::OnBoardTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  def midnight = DAY.in_time_zone("UTC").beginning_of_day

  def dose(minute, units)
    Treatment.new(occurred_at: midnight + minute.minutes, day: DAY,
                  kind: "bolus", insulin: units, source_uid: "b#{minute}")
  end

  test "a dose is all there when it is given and gone after the duration" do
    assert_in_delta 1.0, Insulin::OnBoard.remaining(0), 1e-9
    assert_equal 0.0, Insulin::OnBoard.remaining(Insulin::OnBoard::DIA_MIN)
    assert_equal 0.0, Insulin::OnBoard.remaining(Insulin::OnBoard::DIA_MIN + 60)
  end

  test "insulin not yet given is not on board" do
    assert_equal 0.0, Insulin::OnBoard.remaining(-1)
    assert_equal 0.0, Insulin::OnBoard.remaining(-240)
  end

  # (1 - 120/240) ^ 1.3 = 0.5 ^ 1.3
  test "the curve decays faster than a straight line" do
    half_way = Insulin::OnBoard.remaining(120)

    assert_in_delta 0.5**1.3, half_way, 1e-9
    assert_operator half_way, :<, 0.5, "an exponent above 1 has to bend below the line"
  end

  test "doses add up" do
    board = Insulin::OnBoard.new([ dose(600, 4.0), dose(600, 2.0) ], midnight: midnight)

    assert_in_delta 6.0, board.units_at(600), 1e-9
    assert_in_delta 6.0 * (0.5**1.3), board.units_at(720), 1e-9
  end

  # The point of the lookback: a dose at 22:00 is a third of the way through
  # its four hours when the day being drawn begins.
  test "a dose from the evening before carries over midnight" do
    board = Insulin::OnBoard.new([ dose(-120, 6.0) ], midnight: midnight)

    assert_in_delta 6.0 * (0.5**1.3), board.units_at(0), 1e-9
    assert_equal 0.0, board.units_at(120), "four hours after the dose it is gone"
  end

  test "it reads boluses and SMBs, and ignores everything else" do
    carbs = Treatment.new(occurred_at: midnight + 600.minutes, day: DAY, kind: "carbs",
                          carbs: 40.0, source_uid: "c")
    basal = Treatment.new(occurred_at: midnight + 600.minutes, day: DAY, kind: "temp_basal",
                          rate: 1.2, duration_min: 30, source_uid: "t")
    smb = Treatment.new(occurred_at: midnight + 600.minutes, day: DAY, kind: "smb",
                        insulin: 0.5, source_uid: "s")

    board = Insulin::OnBoard.new([ carbs, basal, smb ], midnight: midnight)

    assert_in_delta 0.5, board.units_at(600), 1e-9
  end

  test "a bolus row with no units on it is not a dose" do
    empty = Treatment.new(occurred_at: midnight + 600.minutes, day: DAY, kind: "bolus",
                          insulin: nil, source_uid: "e")

    refute Insulin::OnBoard.new([ empty ], midnight: midnight).any?
  end
end
