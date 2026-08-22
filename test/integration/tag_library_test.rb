require "test_helper"

class TagLibraryTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
  end

  test "profile lists the library and offers a way to add to it" do
    get profile_path

    assert_response :success
    assert_select ".profile-panel__title", text: "My tags"
    assert_select ".tag-chip span", text: "Sick"
    assert_select "input[name='tag[name]']"
    assert_select "span", text: /Removing a tag takes it off every day/
  end

  test "a new tag lands at the end of the list" do
    assert_difference "Tag.count", 1 do
      post tags_path, params: { tag: { name: "Night shift" } }
    end

    assert_redirected_to profile_path
    assert_equal "Night shift", Tag.ordered.last.name
  end

  test "a duplicate name is refused in plain words" do
    assert_no_difference "Tag.count" do
      post tags_path, params: { tag: { name: "sick" } }
    end

    assert_response :unprocessable_entity
    assert_select ".field-error", text: /already in your list/
  end

  test "a blank name is refused" do
    assert_no_difference "Tag.count" do
      post tags_path, params: { tag: { name: "   " } }
    end

    assert_response :unprocessable_entity
  end

  # The M6 acceptance criterion.
  test "deleting a tag takes it off every day it was on" do
    sick = Tag.find_by!(name: "Sick")
    travel = Tag.find_by!(name: "Travel")
    3.times { |i| DayTag.create!(tag: sick, day: Date.current - i) }
    DayTag.create!(tag: travel, day: Date.current)

    assert_difference "Tag.count", -1 do
      assert_difference "DayTag.count", -3 do
        delete tag_path(sick)
      end
    end

    assert_redirected_to profile_path
    assert_match(/off 3 days/, flash[:notice])
    assert_equal 1, DayTag.count, "the other tag's days are untouched"
  end

  test "deleting a tag that was never used says so quietly" do
    sick = Tag.find_by!(name: "Sick")

    delete tag_path(sick)

    assert_match(/is gone\./, flash[:notice])
  end

  test "a removed tag disappears from every day picker" do
    day = Date.current - 1
    midnight = day.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import([ { measured_at: midnight + 8.hours, value_mgdl: 120,
                              source_uid: "r1", day: day } ])
    DayStat.recompute(day, user: @user)

    # A day only carries a picker once it carries a tag, so give it one.
    DayTag.create!(day: day, tag: Tag.find_by!(name: "Travel"))

    sick = Tag.find_by!(name: "Sick")
    delete tag_path(sick)

    get diary_path

    assert_select ".popover .chip", text: "Sick", count: 0
    assert_select ".popover .chip", text: "Travel", minimum: 1
  end

  test "the library needs a session" do
    delete session_path

    post tags_path, params: { tag: { name: "Sneaky" } }

    assert_redirected_to new_session_path
    assert_equal 6, Tag.count
  end
end
