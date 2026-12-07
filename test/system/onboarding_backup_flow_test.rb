require "application_system_test_case"

# Moving house in a browser (SPEC §8.1, §8.12.5): the link on the welcome screen,
# a real file chosen with a real file field, the receipt, the two questions that
# are still asked, the passkey, and the setup screen that watches the history
# come across.
class OnboardingBackupFlowTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  MADE = Time.utc(2026, 9, 30, 12)

  setup do
    build_a_small_diary
    @path = Rails.root.join("tmp", "system-backup-#{SecureRandom.hex(4)}.berry").to_s
    @lines = written_berry_lines(now: MADE)
    File.binwrite(@path, berry_source(@lines).string)
    erase_everything
  end

  teardown { FileUtils.rm_f(@path) }

  test "a backup chosen on a fresh install brings the diary back, and the app is still asked" do
    with_virtual_authenticator do
      visit onboarding_path
      settle_motion
      click_on "Import from backup"

      assert_selector "h1", text: "Choose your backup file."
      # The field is hidden behind its label, as the photo's is.
      settle_motion
      settle_motion
    attach_file "onboarding[berry]", @path, make_visible: true

      assert_selector "h1", text: "Your backup is ready."
      assert_text "Mia Molvik"
      assert_text "2 readings, 1 treatment"
      settle_motion
      click_on "Use this file"

      # Not asked again: the name, the photo, the dates, the units, the range.
      # Asked as always: what this server's doors are for.
      assert_selector "h1", text: "How do you take your insulin?"
      settle_motion
      find(".choice", text: "A looping app runs my insulin").click
      assert_selector "h1", text: "Which AID app do you use right now?"
      settle_motion
      find(".choice", text: "Trio").click
      assert_selector "h1", text: "Connect Trio."
      settle_motion
      click_on "Continue"

      assert_selector "h1", text: "One last thing: a way back in."
      settle_motion
      click_on "Create account with a passkey"

      assert_text "Setting up your Diaberry"
      perform_enqueued_jobs(only: BerryRestoreJob)

      assert_text "Still waiting on Trio.", wait: 10
      click_on "Enter Diaberry"

      assert_current_path root_path
      user = User.sole_user
      assert_equal "Mia Molvik", user.name
      assert_equal "trio", user.aid_app
      assert_equal 2, GlucoseReading.count
      assert_equal [ "Sick" ], Tag.pluck(:name)
    end
  end

  test "a locked backup asks for its password on a fresh install, and goes on once it has it" do
    locked = Rails.root.join("tmp", "system-locked-#{SecureRandom.hex(4)}.berry").to_s
    write_locked_berry(locked, @lines, "the password it was locked with")

    visit onboarding_path(step: "berry")
    settle_motion
    attach_file "onboarding[berry]", locked, make_visible: true

    assert_selector "input[name='onboarding[berry_password]']"
    assert_no_text "Mia Molvik"

    # Unlock is where every step's primary button is, in the footer beside Back,
    # and the password box is as wide as the step's other fields are.
    assert_selector ".onboard__foot input[type=submit][value=Unlock]"
    assert_selector ".onboard__foot .link-button", text: "Back"
    box = page.evaluate_script("document.querySelector(\"input[name='onboarding[berry_password]']\").getBoundingClientRect().width")
    step = page.evaluate_script("document.querySelector('.onboard__step').getBoundingClientRect().width")
    assert_operator box, :>=, step - 100, "the password box is as wide as the step"

    fill_in "onboarding[berry_password]", with: "not the one, sorry"
    click_on "Unlock"
    assert_text "That is not the password for this backup. Nothing was changed."
    assert_selector "input[name='onboarding[berry_password]']"

    fill_in "onboarding[berry_password]", with: "the password it was locked with"
    click_on "Unlock"
    assert_selector "h1", text: "Your backup is ready."
    assert_text "Mia Molvik"
    assert_text "2 readings, 1 treatment"
    assert_no_selector "input[name='onboarding[berry_password]']"
  ensure
    FileUtils.rm_f(locked) if locked
  end

  test "something that is not a backup is refused where it was chosen, in words" do
    Tempfile.create([ "notes", ".txt" ]) do |notes|
      notes.write("date,time,glucose\n2026-09-01,07:30,6.7\n")
      notes.flush

      visit onboarding_path(step: "berry")
      settle_motion
      attach_file "onboarding[berry]", notes.path, make_visible: true

      assert_text "That is not a Diaberry backup file."
      assert_selector "h1", text: "Choose your backup file."
      assert_no_selector "input[type=submit][value='Use this file']"
      assert_equal 0, ActiveStorage::Blob.count
    end
  end

  test "on a phone the way in is where a thumb finds it, and nothing runs off the screen" do
    resize_to PHONE
    visit onboarding_path

    assert_selector "a", text: "Import from backup"
    assert_no_horizontal_scroll

    settle_motion
    click_on "Import from backup"
    settle_motion
    attach_file "onboarding[berry]", @path, make_visible: true
    assert_selector "h1", text: "Your backup is ready."
    assert_no_horizontal_scroll
  end

  private

  def assert_no_horizontal_scroll
    assert_not page.evaluate_script("document.documentElement.scrollWidth > window.innerWidth"), "the page scrolls sideways"
  end
end
