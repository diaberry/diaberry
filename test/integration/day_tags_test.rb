require "test_helper"

class DayTagsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    travel_to Time.utc(2026, 8, 21, 12)
    @sick = Tag.find_by!(name: "Sick")
    @travel = Tag.find_by!(name: "Travel")
    @date = Current.today - 3
    seed_day(@date)
  end

  teardown { travel_back }

  def seed_day(date)
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import([ { measured_at: midnight + 8.hours, value_mgdl: 120,
                              source_uid: "r-#{date}", day: date } ])
    DayStat.recompute(date, user: @user)
  end

  test "a tag goes on a day and comes back off" do
    assert_difference "DayTag.count", 1 do
      post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }
    end
    assert_response :redirect

    assert_difference "DayTag.count", -1 do
      delete day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }
    end
  end

  test "tagging twice does not double up" do
    post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }

    assert_no_difference "DayTag.count" do
      post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }
    end
  end

  test "removing a tag that was never there is not an error" do
    assert_no_difference "DayTag.count" do
      delete day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }
    end
    assert_response :redirect
  end

  test "a tag can be named instead of numbered, which is what the chips do" do
    post day_tags_path, params: { day: @date.iso8601, name: "Sick" }

    assert_equal [ "Sick" ], DayTag.names_by_day(@date..@date)[@date]

    delete day_tags_path, params: { day: @date.iso8601, name: "Sick" }

    assert_nil DayTag.names_by_day(@date..@date)[@date]
  end

  test "paint mode tags many days at once" do
    days = [ @date, @date - 1, @date - 2 ].map(&:iso8601)

    assert_difference "DayTag.count", 6 do
      post day_tags_path, params: { days: days, tag_ids: [ @sick.id, @travel.id ] }
    end

    assert_equal [ "Sick", "Travel" ], DayTag.names_by_day(@date..@date)[@date]
  end

  test "paint mode takes many days off at once" do
    days = [ @date, @date - 1 ].map(&:iso8601)
    post day_tags_path, params: { days: days, tag_ids: [ @sick.id ] }

    assert_difference "DayTag.count", -2 do
      delete day_tags_path, params: { days: days, tag_ids: [ @sick.id ] }
    end
  end

  test "days in the future cannot be tagged" do
    post day_tags_path, params: { day: (Current.today + 1).iso8601, tag_id: @sick.id }

    assert_response :bad_request
    assert_equal 0, DayTag.count
  end

  test "a request with no day or no tag is refused" do
    post day_tags_path, params: { tag_id: @sick.id }
    assert_response :bad_request

    post day_tags_path, params: { day: @date.iso8601 }
    assert_response :bad_request

    post day_tags_path, params: { day: "not-a-date", tag_id: @sick.id }
    assert_response :bad_request
  end

  test "the turbo stream refreshes every surface that shows the day" do
    post day_tags_path(length: 14), params: { day: @date.iso8601, tag_id: @sick.id,
                                              selected: @date.iso8601 },
         as: :turbo_stream

    assert_response :success
    assert_match "day-cell-#{@date.iso8601}", response.body
    assert_match "day-dot-#{@date.iso8601}", response.body
    assert_match "day-tags-#{@date.iso8601}", response.body
    assert_match "day-detail", response.body
    assert_match "Sick", response.body
  end

  test "the refreshed cell is rebuilt in the window it came from" do
    post day_tags_path(length: 90, start: (@date - 40).iso8601),
         params: { day: @date.iso8601, tag_id: @sick.id }, as: :turbo_stream

    assert_response :success
    assert_match "day-cell-#{@date.iso8601}", response.body
  end

  test "the diary shows the tag on the day afterwards" do
    post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }

    get diary_path

    assert_select "##{'day-cell-' + @date.iso8601} .tag-chip span", text: "Sick"
  end

  test "the daily view shows the tag and offers to take it off" do
    post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }

    get day_path(@date)

    assert_select ".day__tags .tag-chip span", text: "Sick"
    assert_select ".day__tags form[action*=day_tags]"
    assert_select ".day__tags .popover .chip[aria-pressed=true]", text: "Sick"
  end

  test "the cell picker marks which tags are already on" do
    post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }

    get diary_path

    within = "##{'day-cell-' + @date.iso8601}"
    assert_select "#{within} .popover .chip[aria-pressed=true]", text: "Sick"
    assert_select "#{within} .popover .chip[aria-pressed=false]", text: "Travel"
  end

  test "tagging needs a session" do
    delete session_path

    post day_tags_path, params: { day: @date.iso8601, tag_id: @sick.id }

    assert_redirected_to new_session_path
    assert_equal 0, DayTag.count
  end
end
