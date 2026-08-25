require "test_helper"

# The carbs preference, end to end: the toggle, the rail tile and the fourth
# chart all read the same effective value (SPEC §4.8, §8.3.4, §8.6).
class CarbsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
    @date = Date.new(2026, 8, 18)
    @midnight = @date.in_time_zone("UTC").beginning_of_day
  end

  teardown { travel_back }

  def seed_day(carbs: 60.0)
    GlucoseReading.import((0...288).map { |i|
      { measured_at: @midnight + (i * 5).minutes, value_mgdl: 90 + (i % 40) * 4,
        source_uid: "r#{i}", day: @date }
    })
    Treatment.import([
      { occurred_at: @midnight + 480.minutes, day: @date, kind: "bolus",
        insulin: 6.0, carbs: carbs, label: "Meal Bolus", source_uid: "meal" }
    ])
    DayStat.recompute(@date, user: @user)
  end

  # ---- the rail tile ------------------------------------------------------

  test "the tile shows when the last fortnight has carbs in it" do
    seed_day

    get day_path(@date)

    assert_select ".rail-tile__label", text: "Carbs a day"
    assert_select ".rail-tile__number--carb", text: "60"
    assert_select ".rail-tile__unit", text: "g"
  end

  test "no carbs anywhere means no tile" do
    seed_day(carbs: 0.0)

    get day_path(@date)

    assert_select ".rail-tile__label", text: "Carbs a day", count: 0
  end

  # The design leaves the delta chip off this one, so Patterns must not grow
  # one either.
  test "the tile carries no delta chip on patterns" do
    seed_day

    get patterns_path

    assert_select ".rail-tile__label", text: "Carbs a day"
    assert_select ".rail-tile", text: /Carbs a day/ do |tiles|
      assert_empty tiles.first.css(".rail-chip")
    end
  end

  # ---- the toggle ---------------------------------------------------------

  test "the toggle pins the answer and the tile follows it" do
    seed_day

    get profile_path
    assert_select ".toggle-row__title", text: "Count carbohydrates"
    assert_select "button.toggle.toggle--on"

    delete_the_toggle(off: true)

    assert_equal false, @user.reload.count_carbs

    get day_path(@date)
    assert_select ".rail-tile__label", text: "Carbs a day", count: 0
  end

  test "turning it on with no carbs in the data keeps it on" do
    seed_day(carbs: 0.0)

    get profile_path
    assert_select "button.toggle.toggle--on", count: 0

    delete_the_toggle(off: false)

    assert_equal true, @user.reload.count_carbs

    get day_path(@date)
    assert_select ".rail-tile__label", text: "Carbs a day"
    assert_select ".rail-tile__number--carb", text: "0"
  end

  test "the toggle says what it did" do
    seed_day
    delete_the_toggle(off: true)

    assert_equal "Carbohydrates are hidden.", flash[:notice]

    delete_the_toggle(off: false)

    assert_equal "Now counting carbohydrates.", flash[:notice]
  end

  # ---- the chart ----------------------------------------------------------

  test "the fourth chart names both series when carbs are counted" do
    seed_day

    get day_path(@date)

    assert_select ".chart-block[data-chart='onboard']"
    assert_select ".chart-block__head span", text: "Insulin & carbs on board"
    assert_select ".chart-legend .legend--cob"
    assert_select ".chart--onboard path[stroke='var(--butter-bar)']"
    assert_select ".chart--onboard path[fill='var(--blob-butter)']"
    assert_select ".chart--onboard path[stroke='var(--blue-500)']"
  end

  test "with carbs off the chart drops the COB series and its dot" do
    seed_day
    @user.update!(count_carbs: false)

    get day_path(@date)

    assert_select ".chart-block[data-chart='onboard']"
    assert_select ".chart-block__head span", text: "Insulin on board"
    assert_select ".chart-legend .legend--cob", count: 0
    assert_select ".chart--onboard path[stroke='var(--butter-bar)']", count: 0
    assert_select ".chart--onboard path[stroke='var(--blue-500)']"
  end

  test "the scrub gets the samples and knows whether carbs are in them" do
    seed_day

    get day_path(@date)

    assert_select ".day-charts[data-chart-scrub-carbs-value='true']"
    samples = JSON.parse(css_select(".day-charts").first["data-chart-scrub-onboard-value"])

    assert_equal 3, samples.first.length
    assert_equal 0, samples.first[0]
    assert_equal 1440, samples.last[0]
    assert_operator samples.map { it[2] }.max, :>, 0, "the meal is in the series"
  end

  # A toggle that did not change the etag would leave the old rail on screen.
  test "toggling it does not serve the page from before" do
    seed_day

    get day_path(@date)
    etag = response.headers["ETag"]

    @user.update!(count_carbs: false)
    get day_path(@date)

    refute_equal etag, response.headers["ETag"]
  end

  private

  def delete_the_toggle(off:)
    patch profile_path, params: { user: { count_carbs: off ? "0" : "1" } }
    follow_redirect!
  end
end
