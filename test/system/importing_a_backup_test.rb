require "application_system_test_case"

# Import from backup, from the profile, in a browser (SPEC §8.8 item 6b): a real
# file chosen with a real file field, the receipt, the word and the device, and
# the page that watches it go.
class ImportingABackupTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  MADE = Time.utc(2026, 9, 30, 12)

  setup do
    build_a_small_diary
    @path = Rails.root.join("tmp", "system-import-#{SecureRandom.hex(4)}.berry").to_s
    @lines = written_berry_lines(now: MADE)
    File.binwrite(@path, berry_source(@lines).string)
    erase_everything

    @user = create_user(name: "Newcomer Nilsen", units: "mgdl", timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    register_a_passkey
    sign_in_through_recovery
  end

  teardown { FileUtils.rm_f(@path) }

  # The recovery link signs in without registering anything, so the passkey list
  # needs one of its own.
  def register_a_passkey
    client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    raw = client.create(challenge: WebAuthn::Credential.options_for_create(
      user: { id: @user.webauthn_id, name: @user.name }
    ).challenge)
    credential = WebAuthn::Credential.from_create(raw)
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Mac")
  end

  test "a backup chosen in the profile replaces what was written, after the word and the device" do
    with_virtual_authenticator do
      visit profile_path
      # A credential this browser can actually sign with.
      settle_motion
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2

      scroll_to find("#import")
      settle_motion
      attach_file "berry_import[file]", @path, make_visible: true

      assert_selector ".import__who", text: "Mia Molvik"
      assert_text "It keeps every reading, treatment and loop number you already have here."
      assert_equal "Newcomer Nilsen", @user.reload.name, "choosing is not agreeing"

      # The device asks first and the word is checked after, as the delete dialog
      # does: the sentence is said where the button is.
      click_replace
      assert_selector ".field-error", text: "Type REPLACE to confirm."
      assert_equal "Newcomer Nilsen", @user.reload.name

      fill_in "confirm", with: "REPLACE"
      click_replace

      assert_text "Bringing your history across."
      perform_enqueued_jobs(only: BerryRestoreJob)

      assert_text "Your backup is in.", wait: 10
      click_on "Open your diary"

      assert_current_path root_path
      assert_equal "Mia Molvik", @user.reload.name
      assert_equal [ "Sick" ], Tag.pluck(:name)
      assert_equal 2, GlucoseReading.count
      assert_equal 2, @user.passkeys.count, "the account's own keys are where they were"
    end
  end

  # A backup locked with a password (SPEC §8.12.7) asks for it once, and a wrong
  # one is said under the box and changes nothing. After it, it is the receipt and
  # the word and the device as for any other.
  test "a locked backup asks for its password in the profile, and a wrong one changes nothing" do
    locked = Rails.root.join("tmp", "system-locked-#{SecureRandom.hex(4)}.berry").to_s
    write_locked_berry(locked, @lines, "the password it was locked with")

    visit profile_path
    scroll_to find("#import")
    settle_motion
    attach_file "berry_import[file]", locked, make_visible: true

    assert_text "This backup is locked"
    assert_text "Type the password you chose when you downloaded it."
    assert_no_selector ".import__who", text: "Mia Molvik"

    # Unlock, Choose another and Cancel are one row of pills of one size, as the
    # receipt's are one row, and not a big pill over two links.
    pills = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".import-confirm .row .pill")].map((el) => {
        const box = el.getBoundingClientRect()
        return { text: el.value || el.textContent.trim(), top: Math.round(box.top), height: Math.round(box.height) }
      })
    JS
    assert_equal [ "Unlock", "Choose another", "Cancel" ], pills.map { it["text"] }
    assert_equal 1, pills.map { it["height"] }.uniq.size, "the three are one height: #{pills}"
    assert_equal 1, pills.map { it["top"] }.uniq.size, "the three are on one line: #{pills}"

    fill_in "lock[password]", with: "not the one, sorry"
    click_on "Unlock"
    assert_selector ".field-error", text: "That is not the password for this backup. Nothing was changed."
    assert_equal "Newcomer Nilsen", @user.reload.name

    fill_in "lock[password]", with: "the password it was locked with"
    click_on "Unlock"
    assert_selector ".import__who", text: "Mia Molvik"
    assert_button "Replace with this backup"
    assert_equal "Newcomer Nilsen", @user.reload.name, "opening is not agreeing"
  ensure
    FileUtils.rm_f(locked) if locked
  end

  test "a file that cannot be used is refused in the profile, with no device prompt" do
    Tempfile.create([ "notes", ".txt" ]) do |notes|
      notes.write("date,time,glucose\n2026-09-01,07:30,6.7\n")
      notes.flush

      visit profile_path
      scroll_to find("#import")
      settle_motion
      attach_file "berry_import[file]", notes.path, make_visible: true

      assert_selector "#import .field-error", text: "That is not a Diaberry backup file."
      assert_no_button "Replace with this backup"
      assert_equal 0, ActiveStorage::Blob.count
    end
  end

  # The profile is reached from the diary by a link, and that link used to carry
  # the diary's window (`?length=14`). A refusal redirects to plain /profile, so
  # Turbo saw another address, took it for a new page and scrolled to the top on
  # the first refused file. Arrived at by the avatar, as a person does.
  test "the first refused file leaves the page where it was, reached from the diary" do
    Tempfile.create([ "notes", ".txt" ]) do |notes|
      notes.write("not a backup")
      notes.flush

      visit root_path
      find(".avatar-button").click
      assert_selector "#import"
      assert_equal "/profile", URI(current_url).request_uri
      settle_motion
      page.execute_script("window.scrollTo(0, 1500)")
      assert_equal 1500, page.evaluate_script("Math.round(window.scrollY)")

      attach_file "berry_import[file]", notes.path, make_visible: true

      assert_selector "#import .field-error", text: "That is not a Diaberry backup file."
      assert_equal 1500, page.evaluate_script("Math.round(window.scrollY)")
    end
  end

  test "on a phone the receipt fits and the replacing button is reachable" do
    resize_to PHONE
    visit profile_path
    scroll_to find("#import")
    settle_motion
    attach_file "berry_import[file]", @path, make_visible: true

    assert_selector ".import__who", text: "Mia Molvik"
    assert_button "Replace with this backup"
    assert_not page.evaluate_script("document.documentElement.scrollWidth > window.innerWidth"), "the page scrolls sideways"
  end

  private

  # The button is at the foot of the page, at the left, and the install banner
  # floats at the foot of the window, at the left. The page cannot scroll further,
  # so in a window of some heights the banner is over the button and gets the
  # click. This test is about the import, not the banner: a person would close
  # it, and the test takes it out of the way the same way, without a request, so
  # the file that has been chosen stays chosen.
  def click_replace
    page.execute_script("document.querySelectorAll('.install-banner').forEach(banner => banner.remove())")
    click_on "Replace with this backup"
  end
end
