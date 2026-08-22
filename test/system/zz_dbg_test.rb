require "application_system_test_case"
class ZzDbgTest < ApplicationSystemTestCase
  test "weekday toggle keeps your place" do
    user = create_user(timezone: "UTC")
    Current.user = user
    Tag.seed_library!
    rows = []
    (0...20).each do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      Diaberry::SyntheticDay.new(date).readings.each do |r|
        at = midnight + r.minute.minutes
        next if at > Time.current
        rows << { measured_at: at, value_mgdl: (r.mmol * Glucose::Units::MGDL_PER_MMOL).round,
                  source_uid: "s-#{date}-#{r.minute}", day: date }
      end
    end
    GlucoseReading.import(rows)
    (0...20).each { DayStat.recompute(Current.today - it, user: user) }
    token = Rails.application.message_verifier(:passkey_recovery)
                 .generate({ user_id: user.id }, expires_in: 15.minutes)
    visit "/recovery/#{token}"
    visit patterns_path
    assert_selector ".hour-chart"
    page.execute_script("document.querySelector('.hour-chart').scrollIntoView()")
    sleep 0.3
    before = page.evaluate_script("Math.round(window.scrollY)")
    all(".chip--day").first.click
    sleep 0.8
    after = page.evaluate_script("Math.round(window.scrollY)")
    puts "SCROLL before=#{before} after=#{after} pressed=#{all('.chip--day[aria-pressed=true]').length}"
    puts "URL #{current_url.split('?').last}"
  end
end
