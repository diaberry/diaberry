require "application_system_test_case"

class CountingCarbsTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    @date = Current.today - 2
    seed_the_day
    enrol_a_second_device
    sign_in_through_recovery
  end

  # The synthetic generator already puts meals in a day; this carries their
  # grams across, which is what makes the preference derive to "on".
  def seed_the_day
    midnight = @date.in_time_zone("UTC").beginning_of_day
    generated = Diaberry::SyntheticDay.new(@date)

    GlucoseReading.import(generated.readings.map { |reading|
      { measured_at: midnight + reading.minute.minutes,
        value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
        source_uid: "d-#{reading.minute}", day: @date }
    })
    Treatment.import(generated.doses.map { |dose|
      { occurred_at: midnight + dose.minute.minutes, day: @date, kind: dose.kind.to_s,
        insulin: dose.units, label: dose.label, source_uid: "t-#{dose.minute}-#{dose.kind}" }
    } + generated.meals.map { |meal|
      { occurred_at: midnight + meal[:minute].minutes, day: @date, kind: "carbs",
        carbs: meal[:carbs].to_f, label: meal[:label], source_uid: "m-#{meal[:minute]}" }
    })
    DayStat.recompute(@date, user: @user)
  end

  test "the tile and the second series come and go with the toggle" do
    visit day_path(@date)

    assert_selector ".rail-tile__label", text: "Carbs a day"
    assert_selector ".chart-block__head span", text: "Insulin & carbs on board"
    assert_selector ".chart--onboard path[stroke='var(--butter-bar)']", visible: :all

    visit profile_path
    assert_selector ".toggle-row__title", text: "Count carbohydrates"
    find(".toggle-row", text: "Count carbohydrates").find("button.toggle").click

    assert_text "Carbohydrates are hidden."

    visit day_path(@date)

    assert_no_selector ".rail-tile__label", text: "Carbs a day"
    assert_selector ".chart-block__head span", text: "Insulin on board"
    assert_no_selector ".chart--onboard path[stroke='var(--butter-bar)']", visible: :all

    # And back again — the toggle is the pin, not a one-way door.
    visit profile_path
    find(".toggle-row", text: "Count carbohydrates").find("button.toggle").click
    assert_text "Now counting carbohydrates."

    visit day_path(@date)
    assert_selector ".rail-tile__label", text: "Carbs a day"
  end

  test "hovering the on-board chart reads both series out" do
    visit day_path(@date)

    assert_no_selector "[data-chart='onboard'] .chart-tip", visible: true

    find(".chart--onboard").hover

    tip = find("[data-chart='onboard'] .chart-tip", visible: true)
    assert_match(/\d+:\d\d (am|pm)/, tip.find(".chart-tip__time").text)
    assert_match(/\d+\.\d\d U/, tip.find("[data-chart-tip-value]").text)
    assert_match(/\d+ g/, tip.find("[data-chart-tip-second]").text)
    assert_no_selector "[data-chart='onboard'] .chart-crosshair[hidden]", visible: :all
  end

  # The curve is continuous, so the readout should move with the pointer rather
  # than snap between samples.
  test "the readout tracks the pointer along the curve" do
    visit day_path(@date)

    find(".chart--onboard").hover
    middle = find("[data-chart='onboard'] [data-chart-tip-value]", visible: true).text

    # A third of the plot to the left of centre, which on any real day is a
    # different amount of insulin.
    width = find(".chart--onboard").native.size.width
    hover_offset(".chart--onboard", x: -(width / 3))
    earlier = find("[data-chart='onboard'] [data-chart-tip-value]", visible: true).text

    refute_equal middle, earlier
  end

  test "under 860px the sticky bar carries the on-board numbers" do
    resize_to PHONE
    visit day_path(@date)

    find(".chart--glucose").hover

    within(".scrub-bar") do
      assert_text "IOB"
      assert_text "COB"
      assert_match(/\d+\.\d\d U/, find("[data-chart-scrub-target='iobReadout']").text)
      assert_match(/\d+ g/, find("[data-chart-scrub-target='cobReadout']").text)
    end
  end

  test "with carbs off the phone bar drops COB and keeps IOB" do
    @user.update!(count_carbs: false)
    resize_to PHONE
    visit day_path(@date)

    find(".chart--glucose").hover

    within(".scrub-bar") do
      assert_text "IOB"
      assert_no_text "COB"
    end
  end
end
