require "test_helper"

class TimeMachine::SeasonsTest < ActiveSupport::TestCase
  def south?(zone) = TimeMachine::Seasons.south?(zone)

  test "north of the equator January is winter, on the left" do
    assert_equal %i[winter spring summer autumn], TimeMachine::Seasons.sides("Europe/Oslo")
  end

  test "south of the equator only the words change" do
    assert_equal %i[summer autumn winter spring], TimeMachine::Seasons.sides("Australia/Sydney")
  end

  test "places are told apart by where they are" do
    %w[Australia/Sydney Africa/Johannesburg America/Sao_Paulo Africa/Nairobi].each do |zone|
      assert south?(zone), zone
    end
    %w[Europe/Oslo Asia/Singapore].each { assert_not south?(it), it }
  end

  # On Debian, and so in the image, TZInfo's country list is read from
  # zone1970.tab, which has no line of its own for these.
  test "places that share their rules with a neighbour are still placed" do
    %w[Africa/Harare Africa/Lusaka Africa/Gaborone Africa/Dar_es_Salaam Indian/Antananarivo].each do |zone|
      assert south?(zone), zone
    end
  end

  test "older names a browser may send are placed too" do
    %w[America/Buenos_Aires NZ Australia/NSW Brazil/East Chile/Continental US/Samoa].each do |zone|
      assert south?(zone), zone
    end
  end

  test "a zone that is nowhere is north" do
    [ "UTC", "Etc/GMT+3", "", nil, "Not/AZone" ].each { assert_not south?(it), it.inspect }
  end
end
