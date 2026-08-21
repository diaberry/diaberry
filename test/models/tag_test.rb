require "test_helper"

class TagTest < ActiveSupport::TestCase
  test "the default library seeds six tags in order" do
    Tag.seed_library!

    assert_equal [ "Sick", "Exercise", "Travel", "Hormones", "Stress", "Alcohol" ],
                 Tag.ordered.pluck(:name)
  end

  test "seeding twice changes nothing" do
    Tag.seed_library!
    Tag.seed_library!

    assert_equal 6, Tag.count
  end

  test "names are unique regardless of case" do
    Tag.create!(name: "Sick")
    clash = Tag.new(name: "sick")

    assert_not clash.valid?
    assert_includes clash.errors[:name].join, "already in your list"
  end

  test "names are squished" do
    assert_equal "Long haul", Tag.create!(name: "  Long   haul  ").name
  end

  test "a new tag lands at the end of the list" do
    Tag.seed_library!
    added = Tag.create!(name: "Night shift")

    assert_equal added, Tag.ordered.last
  end

  test "deleting a tag takes it off every day" do
    tag = Tag.create!(name: "Sick")
    DayTag.create!(tag: tag, day: Date.new(2026, 8, 18))
    DayTag.create!(tag: tag, day: Date.new(2026, 8, 19))

    assert_difference "DayTag.count", -2 do
      tag.destroy!
    end
  end

  test "a day cannot carry the same tag twice" do
    tag = Tag.create!(name: "Sick")
    DayTag.create!(tag: tag, day: Date.new(2026, 8, 18))

    assert_not DayTag.new(tag: tag, day: Date.new(2026, 8, 18)).valid?
  end

  test "tag names come back grouped by day" do
    sick = Tag.create!(name: "Sick", position: 1)
    travel = Tag.create!(name: "Travel", position: 2)
    DayTag.create!(tag: sick, day: Date.new(2026, 8, 18))
    DayTag.create!(tag: travel, day: Date.new(2026, 8, 18))
    DayTag.create!(tag: sick, day: Date.new(2026, 8, 19))

    grouped = DayTag.names_by_day(Date.new(2026, 8, 17)..Date.new(2026, 8, 19))

    assert_equal [ "Sick", "Travel" ], grouped[Date.new(2026, 8, 18)]
    assert_equal [ "Sick" ], grouped[Date.new(2026, 8, 19)]
    assert_nil grouped[Date.new(2026, 8, 17)]
  end
end
