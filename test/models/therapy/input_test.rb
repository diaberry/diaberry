require "test_helper"

# What an editor sent, read back into the shape the column stores (SPEC §8.11.3).
class Therapy::InputTest < ActiveSupport::TestCase
  def row(**attributes)
    Therapy::Row.new(**{ id: :x, name: "X", type: "num", section: "s" }.merge(attributes))
  end

  def read(row, value, **extra) = Therapy::Input.read(row, value, extra: extra, units: "mmol")

  test "an hour is a whole number from 0 to 23, and nothing else" do
    from = row(type: "hour")

    assert_equal 0, read(from, "0")
    assert_equal 7, read(from, "7")
    assert_equal 23, read(from, "23")
    assert_equal Therapy::Input::UNREADABLE, read(from, "24")
    assert_equal Therapy::Input::UNREADABLE, read(from, "7.5")
    assert_equal Therapy::Input::UNREADABLE, read(from, "")
  end

  test "a list that is the app's own has no Other" do
    open = row(type: "enum", options: %w[A B])
    closed = row(type: "enum", options: %w[A B], closed: true)

    assert_equal "Mine", read(open, Therapy::Input::OTHER, other: "Mine")
    assert_equal Therapy::Input::UNREADABLE, read(closed, Therapy::Input::OTHER, other: "Mine")
    assert_equal "B", read(closed, "B")
    assert_equal Therapy::Input::UNREADABLE, read(closed, "C")
  end

  test "a duration typed in minutes is stored in minutes" do
    length = row(unit: "min", hm: true, dec: 0, step: 5, min: 5, max: 1435)

    assert_equal 90, read(length, "90")
    assert_equal Therapy::Input::UNREADABLE, read(length, "1440")
  end
end
