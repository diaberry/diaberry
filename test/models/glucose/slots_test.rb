require "test_helper"

# The query path (SPEC §4.5). `from_readings` is covered through the charts
# that use it; this is the half that reads the table itself, where the local
# minute is arithmetic on an epoch rather than a Time.
class Glucose::SlotsTest < ActiveSupport::TestCase
  OSLO = "Europe/Oslo".freeze

  test "a reading lands in its local half hour, not its UTC one" do
    # 23:30 UTC in January is 00:30 in Oslo, the day after.
    store(Time.utc(2026, 1, 16, 23, 30), 140, day: Date.new(2026, 1, 17))

    slots = Glucose::Slots.for([ Date.new(2026, 1, 17) ], timezone: OSLO).slots

    assert_equal [ 140 ], filled_values(slots)
    assert_equal 1, slots.find { it.any? }.index      # 00:30 local
    assert_equal 30, slots.find { it.any? }.from_minute
  end

  # The offset is carried forward from one reading to the next, so the day the
  # clocks go forward is the one that would go wrong if it were carried too far.
  test "a day that crosses spring-forward slots both sides in local time" do
    day = Date.new(2026, 3, 29)
    store(Time.utc(2026, 3, 29, 0, 30), 100, day: day)   # 01:30 local, UTC+1
    store(Time.utc(2026, 3, 29, 1, 30), 200, day: day)   # 03:30 local, UTC+2

    slots = Glucose::Slots.for([ day ], timezone: OSLO).slots

    assert_equal [ 100 ], slots[3].percentiles.values.uniq   # 01:30–02:00
    assert_equal [ 200 ], slots[7].percentiles.values.uniq   # 03:30–04:00
    assert_equal 0, slots[5].count, "02:30 local never happened that day"
  end

  test "and the autumn side, where an hour is lived twice" do
    day = Date.new(2026, 10, 25)
    store(Time.utc(2026, 10, 25, 0, 30), 100, day: day)  # 02:30 local, still UTC+2
    store(Time.utc(2026, 10, 25, 1, 30), 200, day: day)  # 02:30 local again, UTC+1

    slots = Glucose::Slots.for([ day ], timezone: OSLO).slots

    assert_equal 2, slots[5].count, "both hours fall in the same local slot"
    assert_equal 100, slots[5].p(0)
    assert_equal 200, slots[5].p(100)
  end

  test "it reads the same slots the in-memory path would" do
    day = Date.new(2026, 6, 10)
    minutes = [ 0, 75, 330, 731, 1439 ]
    minutes.each_with_index do |minute, i|
      # 02:00 is Oslo's UTC offset in June, so a local minute is this instant.
      store(day.in_time_zone(OSLO).beginning_of_day.utc + minute.minutes, 100 + i, day: day)
    end

    queried = Glucose::Slots.for([ day ], timezone: OSLO).slots
    in_memory = Glucose::Slots.from_readings(
      minutes.each_with_index.map { |minute, i| { minute: minute, value: 100 + i } }).slots

    assert_equal in_memory.map(&:count), queried.map(&:count)
    assert_equal in_memory.map(&:percentiles), queried.map(&:percentiles)
  end

  test "no days is no query and no slots" do
    assert_equal 0, Glucose::Slots.for([], timezone: OSLO).slots.count(&:any?)
  end

  private

  def store(at, value, day:)
    GlucoseReading.import([ { measured_at: at, value_mgdl: value, day: day,
                              source_uid: "s-#{at.to_i}-#{value}" } ])
  end

  def filled_values(slots) = slots.select(&:any?).map { it.p(50) }
end
