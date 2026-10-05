require "application_system_test_case"

# The pictures in README.md, taken from the real app over synthetic days
# (SPEC §12), never from anyone's own data. Not part of the suite: it only runs
# when asked, the way the performance budgets do.
#
#   SHOTS=1 bin/rails test test/system/readme_shots_test.rb
#
# They land in docs/guide/img (SHOTS_DIR=... for somewhere else). Run it again
# after the screens change and commit what moved.
class ReadmeShotsTest < ApplicationSystemTestCase
  # Left out of the run unless asked for: a skip inside the test would come
  # after the browser had already started.
  def self.runnable_methods
    ENV["SHOTS"].present? ? super : []
  end

  OUT = Pathname(ENV.fetch("SHOTS_DIR") { Rails.root.join("docs/guide/img").to_s })

  test "take the pictures the README shows" do
    OUT.mkpath
    seed_a_diary
    already_on_a_phone(@user)
    sign_in_through_recovery(@user)
    yesterday = Current.today - 1
    report = Report.create!(title: "Clinic visit summary", preset: "clinic",
                            sections: Report::PRESETS["clinic"],
                            period_start: Current.today - 89, period_end: Current.today)

    on_a_desktop do
      # Patterns first: opening it is what clears the "experiments have
      # answers" banner from the pages after it.
      shoot "patterns", patterns_path, wait: ".tabs", height: 955
      shoot "diary", diary_path(length: 90), wait: ".tabs", height: 900
      shoot "day", day_path(yesterday.iso8601), wait: ".tabs", height: 850
      shoot "therapy", therapy_path, wait: ".tabs", height: 990
      shoot "report", report_path(report), wait: ".report__head", height: 925
    end

    on_a_phone do
      shoot "phone-day", day_path(yesterday.iso8601), wait: ".day-phone"
      shoot "phone-diary", diary_path, wait: "body"
    end
  end

  private

  def seed_a_diary
    ENV["QUIET"] = "1"
    ENV["DAYS"] = "120"
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable
    Rake::Task["dev:seed_synthetic"].invoke
    @user = User.sole_user
    Current.user = @user
  end

  # `height:` is where the picture ends, picked so it does not cut a chart or a
  # row in half.
  def shoot(name, path, wait:, height: nil)
    set_device_metrics(**@metrics, height: height) if height
    visit path
    assert_selector wait
    sleep 1.5 # the page's entrance animation
    page.save_screenshot(OUT.join("#{name}.png").to_s)
    puts "  #{name}.png"
  end

  def on_a_desktop
    resize_to DESKTOP
    @metrics = { width: DESKTOP[0], height: DESKTOP[1], mobile: false, scale: 2 }
    set_device_metrics(**@metrics)
    yield
  end

  def on_a_phone
    @metrics = { width: PHONE[0], height: PHONE[1], mobile: true, scale: 3 }
    set_device_metrics(**@metrics)
    yield
  end

  # Chrome will not make a window narrower than about 500px on a Mac, so a phone
  # is asked for the way a phone emulator asks (see `resize_to`).
  def set_device_metrics(width:, height:, mobile:, scale:)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                    width: width, height: height, deviceScaleFactor: scale, mobile: mobile)
  end
end
