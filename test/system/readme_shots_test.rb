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
  WIDTH = 1360

  test "take the pictures the README shows" do
    OUT.mkpath
    seed_a_diary
    already_on_a_phone(@user)
    sign_in_through_recovery(@user)
    day = a_day_worth_showing
    report = Report.create!(title: "Clinic visit summary", preset: "clinic",
                            sections: Report::PRESETS["clinic"],
                            period_start: Current.today - 89, period_end: Current.today)
    # Patterns is shown by what an experiment is worth: the answer that came
    # back and a run still in progress. The other verdicts are real, and in the
    # app, but they are not what a first look at the tab is for.
    Experiment.where(verdict: %w[unclear coin_toss other flat]).delete_all

    on_a_desktop do
      # Patterns first: opening it is what clears the "experiments have
      # answers" banner from the pages after it.
      shoot "patterns", patterns_path(length: 30), wait: ".tabs", height: 1100
      shoot "diary", diary_path(length: 90), wait: ".tabs", height: 735
      shoot "day", day_path(day.iso8601), wait: ".tabs", height: 820
      shoot "therapy", therapy_path, wait: ".tabs", height: 900
      prepare_the_appointment_desk
      snap "appointments", height: 900
      shoot "report", report_path(report), wait: ".report__head", height: 880
      shoot_the_sharing_section
    end

    on_a_phone do
      shoot "phone-day", day_path(day.iso8601), wait: ".day-phone"
      shoot "phone-diary", diary_path, wait: "body"
      shoot_the_invite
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

  # A recent day that is not "Yesterday" (which the pages spell as a word
  # rather than a date), that the loop ran most of, that the sensor wore all
  # through and that carries no tag: about 85% in range, so there is a meal or
  # two to read and a reason to look.
  def a_day_worth_showing
    DayStat.where(day: (Current.today - 14)..(Current.today - 2)).where("auto_pct >= 75")
           .where.not(day: DayTag.select(:day)).order(sensor_pct: :desc).first(4)
           .min_by { (it.pct_target - 85).abs }.day
  end

  # A visit from a while back, kept the ordinary way, and the next one half
  # written: questions on the list and what they said typed in but not kept.
  def prepare_the_appointment_desk
    visit appointment_desk_path
    ask "Is my breakfast carb ratio too weak?"
    fill_in "agreed_text", with: "Raise the breakfast carb ratio from 11 to 9. Look again in three months."
    click_on "Keep this visit"
    assert_text "Kept."
    Appointment.last.update_columns(visited_on: Current.today - 84)

    visit appointment_desk_path
    ask "Why do I climb after breakfast, even when I bolus early?"
    ask "Two lows between 3 and 5 am. Is it the overnight basal?"
    ask "Can my loop aim lower before exercise?"
    fill_in "agreed_text", with: "Bolus 15 minutes before breakfast. Look at the overnight basal at the next visit."
    assert_selector "button, a, input[type=submit]", text: "Test what they told me"
  end

  # Who's looking out for me, in Profile: the two people and devices the seed
  # shares with, and the buttons that add another. The window is narrower than
  # the other pictures because the page is a single column.
  def shoot_the_sharing_section
    set_device_metrics(**@metrics, width: 860)
    visit profile_path
    assert_selector "#sharing"
    sleep 1.5 # the page's entrance animation
    # On the white card it sits on in the page, with room round it.
    page.execute_script("Object.assign(document.getElementById('sharing').style, { background: '#fff', padding: '28px', borderRadius: '24px' })")
    find("#sharing").native.save_screenshot(OUT.join("sharing.png").to_s)
    puts "  sharing.png"
  end

  # What the person being invited sees on their own phone: the invitation, then
  # the two things to do. Opening it spends the link, so each run makes its own.
  # The address is shown as it would be on a real install.
  def shoot_the_invite
    share, = Share.mint!(name: "Sam", kind: "person")
    token = share.reinvite!
    with_env("APP_ORIGIN" => "https://diaberry.example.com") do
      visit invite_path(link_token: token)
      assert_text "asked you to look out for them"
      snap "phone-invite", height: 1010
      click_on "Show me what to do"
      assert_text "Two things and you're done."
      snap "phone-invite-steps", height: 1010
    end
  end

  def ask(text)
    within(".questions__add") { fill_in "question[text]", with: text }
    click_on "Add"
    assert_selector ".ask-row__text", text: text
  end

  def shoot(name, path, wait:, height: nil)
    visit path
    assert_selector wait
    snap name, height: height
  end

  # `height:` is where the picture ends, picked so it does not cut a chart or a
  # row in half.
  def snap(name, height: nil, width: nil)
    set_device_metrics(**@metrics, width: width || @metrics[:width], height: height || @metrics[:height]) if height || width
    sleep 1.5 # the page's entrance animation
    page.save_screenshot(OUT.join("#{name}.png").to_s)
    puts "  #{name}.png"
  end

  def on_a_desktop
    resize_to DESKTOP
    @metrics = { width: WIDTH, height: DESKTOP[1], mobile: false, scale: 2 }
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
