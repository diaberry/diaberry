require "application_system_test_case"

class ManagingProfileTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_a_day
    register_a_passkey
    sign_in_through_recovery
  end

  # The recovery link signs in without registering anything, so the passkey
  # list needs one of its own.
  def register_a_passkey
    client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    raw = client.create(challenge: WebAuthn::Credential.options_for_create(
      user: { id: @user.webauthn_id, name: @user.name }
    ).challenge)
    credential = WebAuthn::Credential.from_create(raw)
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Mac")
  end

  def seed_a_day
    date = Current.today - 1
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import((0...1440).step(15).map { |minute|
      { measured_at: midnight + minute.minutes, value_mgdl: 95,
        source_uid: "p-#{minute}", day: date }
    })
    DayStat.recompute(date, user: @user)
  end

  # Hover says what the circle does, and it only ever does one thing: with a
  # photo it is the way off it, without one it is the way to a photo. Swapping
  # is therefore remove, then add.
  test "the avatar circle offers Remove photo, then Add photo" do
    @user.avatar.attach(io: File.open(Rails.root.join("app/assets/images/icon-192.png")),
                        filename: "icon.png", content_type: "image/png")
    visit profile_path

    assert_selector ".avatar-field__remove"
    assert_equal "0", overlay_opacity, "the words sit over the photo only on hover"

    find(".avatar-field__remove").hover

    assert_selector ".avatar-field__overlay", text: "Remove photo"
    assert_equal "1", overlay_opacity

    find(".avatar-field__remove").click

    # The initials are back, and so is the offer of a photo.
    assert_no_selector ".avatar-field__remove"
    assert_selector ".initials"
    find(".avatar-field__label").hover

    assert_selector ".avatar-field__overlay", text: "Add photo"
    assert_selector ".avatar-field__label input[type=file]", visible: :all
  end

  # It sat against the whole avatar block, which put it a line above anything
  # it could line up with.
  test "Log out lines up with the chips beside it" do
    visit profile_path

    assert_selector ".chip--loop"

    rows = page.evaluate_script(<<~JS)
      (() => {
        const mid = e => { const r = e.getBoundingClientRect(); return Math.round(r.top + r.height / 2) }
        const out = document.evaluate("//button[normalize-space()='Log out']",
                                      document, null, 9, null).singleNodeValue
        return [ mid(document.querySelector(".chip--loop")), mid(out) ]
      })()
    JS

    assert_in_delta rows.first, rows.last, 1, "Log out is off the chips' line"
  end

  def overlay_opacity
    page.evaluate_script(
      "getComputedStyle(document.querySelector('.avatar-field__overlay')).opacity")
  end

  test "the name is edited in place" do
    visit profile_path

    find(".profile__name span").click
    field = find(".profile__name input")
    field.fill_in with: "Mia Molvik-Berg"
    field.send_keys(:enter)

    assert_selector ".page-title", text: "Mia Molvik-Berg"
    assert_equal "Mia Molvik-Berg", @user.reload.name
  end

  test "the date of birth is set from its own popover" do
    visit profile_path

    find(".chip--quiet", text: "25 years old").click
    within(".chip-editor", text: "25 years old") do
      fill_in "user[dob_year]", with: "1990"
      click_on "Save"
    end

    assert_selector ".chip--quiet", text: "36 years old"
  end

  test "changing the range recolours the preview and rebuilds the numbers" do
    visit profile_path

    green_before = all(".range-preview circle[fill*='green-500']").size

    select "5.6 mmol/L", from: "user[low_display]"

    assert_selector ".notice", text: /worked out again/
    assert_operator all(".range-preview circle[fill*='green-500']").size, :<, green_before

    # the recompute runs in the background; the point here is that the page
    # recoloured and the job was queued
    assert_in_delta 100.9, @user.reload.low_mgdl, 0.1
  end

  test "resetting the range puts the default back" do
    visit profile_path
    select "5.6 mmol/L", from: "user[low_display]"
    assert_selector ".notice"

    click_on "Reset to default"

    assert_selector "option[selected]", text: "3.9 mmol/L"
  end

  test "switching units changes every number on the screen" do
    visit profile_path

    assert_selector "option[selected]", text: "3.9 mmol/L"

    find("label", text: "mg/dL").click

    assert_selector ".notice", text: /Now showing mg\/dL/
    assert_selector "option[selected]", text: "70 mg/dL"

    visit diary_path
    assert_selector ".day-tip__row b", text: /\d{2,3} mg\/dL/, visible: :all
  end

  test "a passkey is renamed in place" do
    visit profile_path

    find(".passkey-row__name span").click
    field = find(".passkey-row__name input")
    field.fill_in with: "Studio Mac"
    field.send_keys(:enter)

    assert_selector ".passkey-row__name span", text: "Studio Mac"
  end

  # The list a person reads when a device goes missing: this one marked, the
  # others revocable, and Revoke asking once before it does it (SPEC §6.1).
  test "the devices list marks this browser and revokes another in two clicks" do
    other = Device.create!(user: @user, name: "Windows PC", browser: "Edge",
                           ip_address: "203.0.113.7",
                           authenticated_at: 3.days.ago, last_seen_at: 2.hours.ago)
    visit profile_path

    assert_selector ".device-row", count: 2
    assert_selector ".device-row__here", text: "this device"
    within(".device-row", text: "Windows PC") do
      assert_text "Edge · 203.0.113.7 · Active 2 hours ago"
      click_on "Revoke"
      assert_selector "button", text: "Really?"
      click_on "Really?"
    end

    assert_text "Windows PC is signed out."
    assert_selector ".device-row", count: 1
    assert_not Device.exists?(other.id)
  end

  # The downloads are POSTs now, because each one carries a fresh assertion
  # (SPEC §6.1) — so the span rides on the form, not on an href.
  # Every form on this page redirects back to it, which Turbo treats as a page
  # refresh — so the morph metas leave the page where it was. Adding four tags
  # used to mean scrolling down four times (SPEC §8.8), and neither half of the
  # list says a word about itself (SPEC §8.8.3).
  #
  # Measured on the field's own position in the viewport rather than on
  # `scrollY`: arming a chip widens it to "Really delete?", which can wrap the
  # chip row and move everything under it — a layout shift that belongs to the
  # label, not to the navigation, and one the browser's scroll anchoring then
  # compensates for by changing `scrollY`.
  test "adding and removing a tag leave the page where it was, and say nothing" do
    visit profile_path
    scroll_to find("input[placeholder='Add a tag']")
    assert_operator page.evaluate_script("Math.round(window.scrollY)"), :>, 200,
                    "the tag field should be well down the page"
    before = field_y

    find("input[placeholder='Add a tag']").set("Cycling")
    click_on "Add"

    assert_selector ".tag-chip", text: "Cycling"
    assert_no_selector ".notice"
    assert_in_delta before, field_y, 4

    # And again, from where the first one left us.
    find("input[placeholder='Add a tag']").set("Swimming")
    click_on "Add"

    assert_selector ".tag-chip", text: "Swimming"
    assert_in_delta before, field_y, 4

    # Taking one off is the same journey — a DELETE that redirects here — and it
    # also proves the armed state survives being morphed over: the class is the
    # state, so the second click is the one that removes it.
    find(".tag-chip", text: "Swimming").find(".tag-chip__remove").click
    assert_selector ".tag-chip.is-armed", text: "Really delete?"
    armed = field_y
    find(".tag-chip.is-armed .tag-chip__remove").click

    assert_no_selector ".tag-chip", text: "Swimming"
    assert_no_selector ".notice"
    assert_in_delta armed, field_y, 4
  end

  # Where the tag field sits on the screen, which is what "the page did not
  # move" means to the person typing in it.
  def field_y
    page.evaluate_script(
      "Math.round(document.querySelector(\"input[placeholder='Add a tag']\")" \
      ".getBoundingClientRect().top)")
  end

  # A span changes nothing outside its own section, so it is a frame: a
  # whole-page visit threw the page back to the top every time you picked a
  # length, and this section is at the bottom of a long one (SPEC §8.8.6).
  test "the export span changes what the buttons will fetch, without moving the page" do
    visit profile_path
    scroll_to find(".chip", text: "Everything")
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 200, "the export section should be well down the page"

    click_on "2 weeks"

    assert_selector ".chip[aria-pressed=true]", text: "2 weeks"
    assert_selector "form[action*='span=14'] button", text: "Download CSV"
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 4
  end

  # The word says you meant it, the passkey says it is you, and the order of the
  # two refusals matters: the ceremony runs first, then the server checks the
  # word (SPEC §6.1).
  test "deleting the account needs the word typed and the device in your hand" do
    with_virtual_authenticator do
      visit profile_path
      # A credential this browser can actually sign with — the setup's passkey
      # exists only in the database.
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2

      click_on "Delete your account"
      assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
      click_on "Delete everything"

      assert_text "Type DELETE to confirm."
      assert_equal 1, User.count

      click_on "Delete your account"
      fill_in "confirm", with: "DELETE"
      click_on "Delete everything"

      assert_text "Type 1 Diabetes."
      assert_equal 0, User.count
      assert_equal 0, GlucoseReading.count
    end
  end

  # Removing a way in is the other action a stolen, unlocked, signed-in device
  # must not be able to take on the strength of its session alone.
  test "removing a passkey asks the device to prove itself" do
    @user.passkeys.sole.update!(nickname: "Old laptop")

    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2

      # The one from setup, which exists in the database but not in this
      # browser's authenticator — proved with the credential just added.
      within(".passkey-row", text: "Old laptop") { click_on "✕" }

      assert_text "That passkey is gone"
      assert_selector ".passkey-row", count: 1
      assert_equal 1, Passkey.count
    end
  end

  # ---- where my data comes from ----------------------------------------

  test "Copy flips to Copied" do
    default_mode

    visit profile_path
    grant_clipboard
    click_on "Manage"
    within(".source-field", text: "Address") { click_on "Copy" }

    assert_text "Copied"
    assert_equal UploadCredential.address,
                 page.evaluate_async_script("navigator.clipboard.readText().then(arguments[0])")
  end

  test "the eye shows the new password for six seconds" do
    default_mode

    visit profile_path(manage: 1)
    # Rotating is confirm-twice, like every other destructive button here.
    2.times { find("button[title='Give me a new password']").click }

    assert_text "This is a new password. Nothing uploads until it is in your app."
    password = find("[data-reveal-target=plain]", visible: :all).text(:all)
    assert_match(/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/, password)
    # It starts masked, and the twelve bullets are what is on screen.
    assert_no_text password

    # The real wait is six seconds; the controller takes it as a value, so the
    # test does not have to spend them.
    page.execute_script("document.querySelector('[data-controller=reveal]').dataset.revealMsValue = '400'")
    find("button[title='Show the password']").click

    assert_text password
    # And re-masks itself without being asked.
    assert_no_text password
  end

  private

  def default_mode
    UploadCredential.mint!(claimed: true) unless UploadCredential.exists?
    @user.update!(source_mode: "default", aid_app: "trio")
  end

  def grant_clipboard
    page.driver.browser.execute_cdp("Browser.grantPermissions",
                                    origin: page.server_url,
                                    permissions: [ "clipboardReadWrite", "clipboardSanitizedWrite" ])
  end
end
