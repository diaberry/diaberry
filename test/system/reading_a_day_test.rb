require "application_system_test_case"

class ReadingADayTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    @date = Current.today - 2
    seed_the_day
    sign_in_through_recovery
  end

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
    } + generated.basal.map { |segment|
      { occurred_at: midnight + segment.minute.minutes, day: @date, kind: "temp_basal",
        rate: segment.rate, duration_min: segment.length.to_f, automatic: segment.automatic,
        source_uid: "b-#{segment.minute}" }
    })
    DayStat.recompute(@date, user: @user)
  end

  def sign_in_through_recovery
    token = Rails.application.message_verifier(:passkey_recovery)
                 .generate({ user_id: @user.id }, expires_in: 15.minutes)
    visit "/recovery/#{token}"
  end

  test "the three charts render and the desktop scrub reads a value out" do
    visit day_path(@date)

    assert_selector ".chart--glucose"
    assert_selector ".chart--bolus"
    assert_selector ".chart--basal"
    assert_no_selector ".chart-tip", visible: true

    find(".chart--glucose").hover

    assert_selector ".chart-tip", visible: true
    assert_selector ".day-charts__guide", visible: true
    assert_match(/\d+:\d\d (am|pm)/, find(".chart-tip__time").text)
    assert_match(/\d/, find(".chart-tip__value").text)
  end

  test "moving away clears the readout" do
    visit day_path(@date)
    find(".chart--glucose").hover
    assert_selector ".chart-tip", visible: true

    find(".day__title").hover

    assert_no_selector ".chart-tip", visible: true
  end

  test "under 860px the readout is a sticky bar instead" do
    resize_to PHONE
    visit day_path(@date)

    assert_text "Drag across the charts to read your day."
    assert_no_selector ".scrub-bar", visible: true

    find(".chart--glucose").hover

    assert_selector ".scrub-bar", visible: true
    assert_no_selector ".chart-tip", visible: true
    within(".scrub-bar") { assert_match(/\d+:\d\d (am|pm)/, find(".scrub-bar__time").text) }
  end

  test "the header walks from day to day and back to the diary" do
    visit day_path(@date)

    assert_selector ".period__label--static", text: /\w+, \d+ \w+/

    find("a[rel=prev]").click
    assert_current_path %r{/days/#{@date - 1}}

    find("a[rel=next]").click
    assert_current_path %r{/days/#{@date}}

    find(".day__head a.period__step").click
    assert_selector ".calendar--desktop"
  end

  test "opening a day from the diary and coming back keeps the window" do
    visit diary_path(length: 30)

    # the seeded day, not whichever cell happens to be last
    find(".calendar--desktop a[href*='#{@date}']").click
    assert_selector ".chart--glucose"

    find(".day__head a.period__step").click

    assert_selector ".period__label", text: "Last month"
  end
end
