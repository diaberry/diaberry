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

  # The buttons that make a new password ask for the device in your hand, so the
  # browser's own authenticator has to hold a passkey this account knows. The one
  # above is a fake client's, which no browser can answer with: this one is
  # registered the way a person does it, from the page (SPEC §6.1).
  def with_a_passkey_in_the_browser
    with_virtual_authenticator do |authenticator|
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2
      yield authenticator
    end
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

    # Said under the range itself, not in a banner at the top of the page
    assert_selector ".section-note", text: /worked out again/
    assert_no_selector ".notice"
    assert_operator all(".range-preview circle[fill*='green-500']").size, :<, green_before

    # the recompute runs in the background; the point here is that the page
    # recoloured and the job was queued
    assert_in_delta 100.9, @user.reload.low_mgdl, 0.1
  end

  test "resetting the range puts the default back" do
    visit profile_path
    select "5.6 mmol/L", from: "user[low_display]"
    assert_selector ".section-note"

    click_on "Reset to default"

    assert_selector "option[selected]", text: "3.9 mmol/L"
  end

  test "switching units changes every number on the screen" do
    visit profile_path

    assert_selector "option[selected]", text: "3.9 mmol/L"

    find("label", text: "mg/dL").click

    # The new unit on the screen is the whole answer
    assert_selector "option[selected]", text: "70 mg/dL"
    assert_selector "label.chip.chip--on", text: "mg/dL"
    assert_no_selector ".notice"

    visit diary_path
    assert_selector ".day-tip__row b", text: /\d{2,3} mg\/dL/, visible: :all
  end

  # A save that worked says nothing, so one that did not has to (SPEC §8.8). The
  # browser is told there is no network the way it would be: `fetch` rejects,
  # which is what every one of Turbo's requests goes through.
  test "a press that cannot reach the server says so under the control and works when tried again" do
    visit profile_path
    assert_selector "label.chip.chip--on", text: "mmol/L"

    page.execute_script(<<~JS)
      window.__fetch = window.fetch
      window.fetch = () => Promise.reject(new TypeError("Failed to fetch"))
    JS
    find("label", text: "mg/dL").click

    assert_selector "form:has(#units-mgdl) ~ [data-save-failure-line]",
                    text: "Could not reach Diaberry, so that was not saved."
    # A connection that is not there is not a bug to report, so no link.
    assert_no_selector "[data-save-failure-line] a"
    assert_no_selector ".notice"
    # Nothing changed, and the chip is back where the server last put it: left
    # on mg/dL, choosing mg/dL again would raise no `change` and send nothing.
    assert_selector "label.chip.chip--on", text: "mmol/L"
    assert_no_selector "#units-mgdl:checked", visible: :all
    assert_equal "mmol", @user.reload.units

    page.execute_script("window.fetch = window.__fetch")
    find("label", text: "mg/dL").click

    assert_selector "option[selected]", text: "70 mg/dL"
    assert_no_selector "[data-save-failure-line]"
    assert_equal "mgdl", @user.reload.units
  end

  # The link to the issue form rides under the "ran into a problem" sentence,
  # close to it (a line's gap, not a section's), in a new tab, and goes with
  # the sentence (SPEC §8.8 item 7). Nothing here requests it: this only reads the element.
  def assert_report_link_under_the_sentence
    line = find("[data-save-failure-line]")
    link = line.find("a.link-button", text: "Report a problem")

    assert_equal Help.report_url(screen: "Profile"), link[:href]
    assert_equal "_blank", link[:target]
    assert_equal %w[noopener noreferrer], link[:rel].split.sort
    assert_equal "false", link["data-turbo"]

    gap = page.evaluate_script(<<~JS)
      (() => {
        const line = document.querySelector("[data-save-failure-line]")
        const sentence = line.querySelector(".field-error").getBoundingClientRect()
        const link = line.querySelector("a").getBoundingClientRect()
        return link.top - sentence.bottom
      })()
    JS
    assert_in_delta 8, gap, 2, "the link sits a line's gap under the sentence, not a section's"
  end

  test "a server error is said under the control, and the profile is not replaced by the error page" do
    visit profile_path
    toggle = find(".toggle-row", text: "Count carbohydrates")
    scroll_to toggle

    page.execute_script(<<~JS)
      window.fetch = () => Promise.resolve(new Response(
        "<html><head><title>500</title></head><body><h1>Something went wrong</h1></body></html>",
        { status: 500, headers: { "Content-Type": "text/html" } }))
    JS
    toggle.find("button.toggle").click

    assert_selector "[data-save-failure-line]",
                    text: "Diaberry ran into a problem, so that may not have been saved."
    assert_no_text "Something went wrong"
    assert_report_link_under_the_sentence
    assert_selector ".toggle-row", text: "Count carbohydrates"
    assert_selector ".toggle-row button.toggle:not([disabled])"
    assert_not @user.reload.carbs_pinned?, "nothing was written"
  end

  test "a date that cannot be saved keeps what was typed, and the line stays inside the popover" do
    visit profile_path
    page.execute_script("window.fetch = () => Promise.reject(new TypeError('Failed to fetch'))")

    find(".chip--quiet", text: "25 years old").click
    within(".chip-editor", text: "25 years old") do
      fill_in "user[dob_year]", with: "1990"
      click_on "Save"

      assert_selector "[data-save-failure-line]", text: /Could not reach Diaberry/
      assert_field "user[dob_year]", with: "1990"
    end
  end

  # Not mistaken for a failure: a 422 is the app's own "no, and here is why", and
  # the page that comes back says it, under the name.
  test "a date that is not one is said by the page, not by the failure line" do
    visit profile_path

    find(".chip--quiet", text: "25 years old").click
    within(".chip-editor", text: "25 years old") do
      fill_in "user[dob_day]", with: "31"
      fill_in "user[dob_month]", with: "2"
      click_on "Save"
    end

    assert_selector "#identity-error", text: /not a date/
    assert_no_selector "[data-save-failure-line]"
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
  # others signed out from here, and Sign out asking once before it does it (SPEC §6.1).
  test "the devices list marks this browser and revokes another in two clicks" do
    other = Device.create!(user: @user, name: "Windows PC", browser: "Edge",
                           ip_address: "203.0.113.7",
                           authenticated_at: 3.days.ago, last_seen_at: 2.hours.ago)
    visit profile_path

    assert_selector ".device-row", count: 2
    assert_selector ".device-row__here", text: "this device"
    within(".device-row", text: "Windows PC") do
      assert_text "Edge · 203.0.113.7 · Active 2 hours ago"
      click_on "Sign out"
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

  # A file download does not navigate, so nothing replaced the page and nothing
  # cleared the button: it read "Waiting for your device..." for good, after the
  # device had answered and the file had arrived.
  # A dialog the server sends back open has to be the modal on top of the page,
  # not a box left in it below the fold: the page morphs in place, which patches
  # `open` onto a dialog that was closed for the render and reconnects nothing.
  def assert_on_top_of_the_page
    assert page.evaluate_script("document.querySelector('#danger dialog').matches(':modal')"),
           "the dialog is open but not modal"
  end

  test "the download button comes back once the device has answered" do
    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2

      button = "form[action*='/export/csv'] button"
      scroll_to find(button, text: "Download CSV files")
      find(button, text: "Download CSV files").click

      assert_selector "#{button}:not([disabled])", text: "Download CSV files", wait: 8
      assert_no_text "Waiting for your device"
    end
  end

  # A new way in is vouched for by one already here (SPEC §6.1). On a device a
  # passkey opened that is two taps, each its own ceremony and its own click: the
  # first proves it is you and the button says what comes next, the second
  # registers. A recovery link's device, with nothing to prove with, is one tap
  # (every other test here). The second tap is on another authenticator because a
  # device that already holds a passkey for the account refuses a second, by design.
  test "adding a passkey from a device a passkey opened takes two taps, the first to prove it" do
    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2

      page.driver.browser.manage.delete_all_cookies
      visit new_session_path
      click_on "Sign in with your passkey"
      assert_no_current_path new_session_path
      visit profile_path

      click_on "Add a passkey"

      assert_selector "button", text: "Now add the new passkey"
      assert_selector ".passkey-row", count: 2, wait: 0
    end

    with_virtual_authenticator do
      click_on "Now add the new passkey"

      assert_selector ".passkey-row", count: 3
      assert_text "That device can open Diaberry now."
      assert_selector "button", text: "Add a passkey"
    end
  end

  # The buttons are far down a long page. A refusal used to arrive as a banner at
  # the very top, a long scroll from the button that was pressed.
  test "a wrong passkey is said under the download buttons, and the page stays down there" do
    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2
      # The browser now holds a passkey this account no longer knows: the wrong one.
      Passkey.order(:id).last.destroy!

      button = "form[action*='/export/csv'] button"
      scroll_to find(button, text: "Download CSV files")
      find(button, text: "Download CSV files").click

      message = ".export__downloads + .field-error[role=alert]"
      assert_selector message, text: "That passkey is not registered here. Use the one you signed in with."
      assert_no_selector ".notice--alert"
      assert_operator page.evaluate_script("Math.round(window.scrollY)"), :>, 200,
                      "not thrown back to the top of the page"
      assert page.evaluate_script(<<~JS), "the message is on screen, not below the fold"
        (function () { var r = document.querySelector(".export__downloads + .field-error").getBoundingClientRect();
                       return r.top >= 0 && r.bottom <= window.innerHeight })()
      JS
    end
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

      # Said inside the dialog, which is still open, not in a banner behind it.
      assert_selector "dialog[open] .field-error", text: "Type DELETE to confirm."
      assert_on_top_of_the_page
      assert_no_selector ".notice--alert"
      assert_equal 1, User.count

      fill_in "confirm", with: "DELETE"
      click_on "Delete everything"

      assert_text "Type 1 Diabetes."
      assert_text "Everything is gone. Diaberry is empty again."
      assert_equal 0, User.count
      assert_equal 0, GlucoseReading.count
    end
  end

  # The avatar on the profile is a link to the page it is on. Pressed again and
  # again it used to replace the whole page each time: the scroll thrown to the
  # top, and the entrance played twice over, the cached preview's and the page's.
  # Now it is a refresh that morphs, so the same nodes stay on the page.
  test "pressing the avatar on the profile refreshes it in place" do
    visit profile_path
    settle_motion
    page.execute_script(<<~JS)
      window.__page = document.querySelector(".view-rise")
      window.__loads = 0
      document.addEventListener("turbo:load", () => { window.__loads += 1 })
    JS

    2.times do |i|
      find(".avatar-button").click
      page.document.synchronize(5) do
        raise Capybara::ExpectationNotMet, "the page has not refreshed yet" unless page.evaluate_script("window.__loads") > i
      end
    end

    assert page.evaluate_script("window.__page === document.querySelector('.view-rise')"),
           "the page was replaced, not refreshed in place"
  end

  # The offer of a copy sits in the dialog of the screen someone is leaving by, so
  # it must not close it, and must not delete a thing.
  test "taking a copy from the delete dialog leaves the dialog open and usable" do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?

    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2

      click_on "Delete your account"
      assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
      assert_text "Want a backup of your Diaberry data (just in case)?"

      # The button opens the password card inside the dialog, and the card's own
      # button asks for the device (SPEC §8.12.7).
      within("dialog[open]") { click_on "Download a full backup" }
      assert_selector "dialog[open] #lock-danger", visible: :visible
      suggestion = find("dialog[open] #lock-danger input[name='lock[password]']").value
      find("dialog[open] #lock-danger input[name='lock[password_confirmation]']").set(suggestion)

      button = "dialog[open] #lock-danger button[data-webauthn-target='button']"
      find(button, text: "Lock and download").click
      assert_selector "dialog[open] #lock-danger", visible: :hidden, wait: 8
      assert_no_text "Waiting for your device"

      assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
      assert_on_top_of_the_page
      assert_equal 1, User.count

      # And the word can still be typed into it.
      fill_in "confirm", with: "DEL"
      assert_field "confirm", with: "DEL"
    end
  end

  # One thing at a time: while the password card is open it is the dialog's whole
  # content, with room for the whole password and one Cancel, and Cancel gives the
  # question back (SPEC §8.8 item 9).
  test "the password card takes the delete dialog over, and Cancel gives the question back" do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?

    visit profile_path
    click_on "Delete your account"
    assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
    assert_field "confirm"
    assert_button "Delete everything"

    within("dialog[open]") { click_on "Download a full backup" }
    assert_selector "dialog[open] #lock-danger", visible: :visible
    assert_selector "dialog[open] .dialog__head span", text: "Back up first"
    assert_no_selector "dialog[open] .dialog__head span", text: "Delete everything?"

    assert_no_field "confirm"
    assert_no_button "Delete everything"
    assert_no_text "Want a backup of your Diaberry data (just in case)?"
    assert_no_selector "dialog[open] button", text: "Download a full backup"
    assert_selector "dialog[open] button", text: "Cancel", count: 1
    suggestion = "dialog[open] #lock-danger input[name='lock[password]']"
    assert_not page.evaluate_script("(() => { const el = document.querySelector(#{suggestion.to_json}); return el.scrollWidth > el.clientWidth })()"),
               "the whole password has to be there to be read"

    within("dialog[open]") { click_on "Cancel" }
    assert_no_selector "dialog[open] #lock-danger", visible: :visible
    assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
    assert_no_selector "dialog[open] .dialog__head span", text: "Back up first"
    assert_field "confirm"
    assert_button "Delete everything"
    assert_text "Want a backup of your Diaberry data (just in case)?"
    assert_selector "dialog[open] button", text: "Download a full backup"
    assert_equal "lock-danger", page.evaluate_script("document.activeElement.getAttribute('aria-controls')"),
                 "the way back puts the focus on the button that opened the card"

    # Shut with the card open, the dialog opens again as the question, not the card.
    within("dialog[open]") { click_on "Download a full backup" }
    assert_selector "dialog[open] #lock-danger", visible: :visible
    find("dialog[open] .dialog__close").click
    assert_no_selector "dialog[open]"
    click_on "Delete your account"
    assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
    assert_field "confirm"
    assert_no_selector "dialog[open] #lock-danger", visible: :visible
  end

  # The passkey is asked for after the word is typed, so a wrong passkey with the
  # right word is the dialog's other refusal, and it is said in the same place.
  test "a wrong passkey in the delete dialog is said inside it, and nothing is deleted" do
    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2
      Passkey.order(:id).last.destroy!

      click_on "Delete your account"
      fill_in "confirm", with: "DELETE"
      click_on "Delete everything"

      assert_selector "dialog[open] .field-error", text: "That passkey is not registered here. Use the one you signed in with."
      assert_on_top_of_the_page
      assert_no_selector ".notice--alert"
      assert_equal 1, User.count
    end
  end

  # The server's refusal of a backup comes back to the dialog with the card open
  # and the sentence in it (SPEC §8.8 item 9), and the card stays: it is the
  # dialog's whole content while it is open, and its line is the thing to read.
  test "a refused backup from the delete dialog comes back as the open card with its sentence" do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?

    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2
      Passkey.order(:id).last.destroy!

      click_on "Delete your account"
      within("dialog[open]") { click_on "Download a full backup" }
      suggestion = find("dialog[open] #lock-danger input[name='lock[password]']").value
      find("dialog[open] #lock-danger input[name='lock[password_confirmation]']").set(suggestion)
      within("dialog[open]") { click_on "Lock and download" }

      assert_selector "dialog[open] #lock-danger .field-error", text: "That passkey is not registered here. Use the one you signed in with."
      assert_no_field "confirm"
      sleep 0.5
      assert_selector "dialog[open] #lock-danger .field-error", text: "That passkey is not registered here.", wait: 1
      assert_equal 1, User.count

      within("dialog[open]") { click_on "Cancel" }
      assert_field "confirm"
    end
  end

  # A cross in a list of passkeys is far from the top of a long page, and the
  # refusal used to be a banner up there.
  test "a wrong passkey on a removal is said under the row, and the page stays put" do
    @user.passkeys.sole.update!(nickname: "Old laptop")
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Second device")

    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 3
      # The browser now holds a passkey this account no longer knows: the wrong one.
      Passkey.order(:id).last.destroy!

      scroll_to find(".passkey-row", text: "Second device")
      within(".passkey-row", text: "Second device") { find(".archive-row__remove").click }

      assert_selector ".passkey-row", count: 2
      within(".passkey-row", text: "Second device") do
        assert_selector ".field-error:not([hidden])",
                        text: "That passkey is not registered here. Use the one you signed in with."
      end
      within(".passkey-row", text: "Old laptop") { assert_no_selector ".field-error:not([hidden])" }
      assert_no_selector ".notice--alert"
      assert_equal 2, Passkey.count
      assert_operator page.evaluate_script("Math.round(window.scrollY)"), :>, 200,
                      "not thrown back to the top of the page"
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
      within(".passkey-row", text: "Old laptop") { find(".archive-row__remove").click }

      assert_text "That passkey is gone"
      assert_selector ".passkey-row", count: 1
      assert_equal 1, Passkey.count
    end
  end

  # ---- where my data comes from ----------------------------------------

  # Everything in this section answered with a whole-page visit, which threw the
  # page to the top and shut the panel with it — so the way back to what you
  # were doing was to scroll down and press Manage again (user report: "please dont
  # scroll up cause there i need to go again down > manage.. bad!").
  test "the panel stays open and the page stays put through its own actions" do
    with_a_passkey_in_the_browser do
      default_mode

      visit profile_path(manage: 1)
      scroll_to find(".source__apps")
      before = page.evaluate_script("Math.round(window.scrollY)")
      assert_operator before, :>, 200, "the panel should be well down the page"

      # Each of these changes the panel's own height — a line of text arrives, or
      # the whole shape of it does — and the browser's scroll anchoring shifts a
      # few pixels to hold the content steady, which is the behaviour we want.
      # What is being guarded against is a move of about 1,250: the top of the
      # page, which is where every one of these used to land.
      settled = 24

      within(".source__apps") { click_on "Loop" }

      assert_text "Now set up for Loop."
      assert_selector ".source__panel", visible: true
      assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), settled,
                      "changing the AID moved the page"

      find("button[title='Give me a new password']").click
      within(".source-field__confirm") { click_on "Replace" }

      assert_text "This is a new password."
      assert_selector ".source__panel", visible: true
      assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), settled,
                      "a new password moved the page"

      click_on "Read from a Nightscout instead"

      assert_selector ".source__switch", text: "Connect Loop directly to Diaberry"
      assert_selector ".source__panel", visible: true
      assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), settled,
                      "switching mode moved the page"
    end
  end

  # A new phone: the wizard's other-device panel, from the Manage panel, for the
  # person who already has an AID connected and otherwise had to message the
  # address and the password to themselves (2026-09-11).
  test "the Manage panel sets a replacement phone up with a code" do
    with_a_passkey_in_the_browser do
      default_mode

      visit profile_path(manage: 1)
      click_on "Set it up from another device"

      assert_selector ".selflink--ask", text: /makes a new one/
      assert_no_selector ".source-field__label", text: "Password"
      click_on "Make a new password"

      assert_selector "svg.connect-qr"
      assert_text "This carries a new password."
      assert_selector ".source__panel", visible: true

      choose "Send a link", allow_label_click: true
      assert_selector ".selflink__pane[data-pane='link'] .connect-field__value", visible: true, text: %r{/s/}

      click_on "Hide this"
      assert_selector ".source-field__label", text: "Password"
      assert_no_selector ".selflink"
    end
  end

  # The same expansion as the Therapy sheet and the desk's last visit
  # (SPEC §7.3): what Manage opens grows into place, and collapses on the way
  # out rather than vanishing.
  test "what Manage opens grows into place, and collapses on the way out" do
    default_mode
    visit profile_path

    watch_height(".source__panel")
    click_on "Manage"
    assert_selector ".source__panel", visible: true
    sleep 0.6
    grew_through_the_middle "the panel appeared at full height"

    watch_height(".source__panel")
    click_on "Manage"
    assert_no_selector ".source__panel", visible: true
    sleep 0.6
    grew_through_the_middle "the panel vanished in one frame"
  end

  # Green while it is open, and no hairline between the button and what it
  # opened (user report: "its ugly").
  test "Manage lights up while its panel is open, with no rule under it" do
    default_mode
    visit profile_path

    toggle = find(".source__manage-toggle")
    shut = background_of(".source__manage-toggle")

    toggle.click

    assert_selector ".source__panel", visible: true
    # The pointer is still on the button after a click, and an open Manage
    # darkens on hover like any other primary pill — so this steps off it first
    # and then asks what colour it rests at.
    find(".source__name").hover
    assert_settles token_colour("--green-500"), ".source__manage-toggle"
    assert_not_equal shut, background_of(".source__manage-toggle")
    assert_equal "0px", page.evaluate_script(
      "getComputedStyle(document.querySelector('.source__panel')).borderTopWidth")
    # And one gap above the panel rather than two: with no rule to sit either
    # side of, 16 and 16 left the status line stranded from its own fields
    # (user report: "why address and trio here is so far from each other").
    assert_equal "0px", page.evaluate_script(
      "getComputedStyle(document.querySelector('.source__panel')).paddingTop")
    assert_operator find(".source__app", match: :first).rect.y - find(".source__line").rect.y,
                    :<, 60, "the first field is a long way under the line"
  end

  # Address and Password were a label column, a box and a pill or a circle
  # beside it, in two layouts. Now one shape, the wizard's, on both screens.
  test "each credential is a label over one box with its button inside, the same on a phone and a desktop" do
    default_mode

    [ DESKTOP, PHONE ].each do |size|
      resize_to size
      visit profile_path(manage: 1)
      assert_selector ".source__apps"

      fields = page.evaluate_script(<<~JS)
        [...document.querySelectorAll(".source-field")].map((field) => {
          const label = field.querySelector(".connect-field__label").getBoundingClientRect()
          const box = field.querySelector(".connect-field__box").getBoundingClientRect()
          const action = field.querySelector(".connect-field__box button").getBoundingClientRect()
          return { label_bottom: label.bottom, box_top: box.top, box_left: box.left, box_right: box.right,
                   box_height: box.height, action_inside: action.left >= box.left && action.right <= box.right,
                   text: field.querySelector(".connect-field__label").textContent.trim() }
        })
      JS

      assert_equal %w[Address Password], fields.map { it["text"] }
      fields.each do |field|
        assert_operator field["box_top"], :>=, field["label_bottom"] - 1, "the label is over its box at #{size.first}px"
        assert field["action_inside"], "its button is inside the box at #{size.first}px"
      end
      assert_in_delta fields.first["box_left"], fields.last["box_left"], 1
      assert_in_delta fields.first["box_right"], fields.last["box_right"], 1
      assert_in_delta fields.first["box_height"], fields.last["box_height"], 1, "the two boxes are different heights at #{size.first}px"
    end
  end

  # Beside the chips Log out hung off the right edge of the last line, and at a
  # few widths fell to the left instead. On a phone it has a line of its own, at
  # the left, whatever the chips did; with the loop's chip showing, as it is for
  # anyone whose data is arriving.
  test "on a phone Log out has a line of its own under the chips, at the left" do
    GlucoseReading.create!(measured_at: 3.minutes.ago, value_mgdl: 110, source_uid: "now-1", day: Current.today)
    resize_to PHONE
    visit profile_path
    assert_selector ".chip--loop"

    box = page.evaluate_script(<<~JS)
      (() => {
        const chips = [ ...document.querySelectorAll(".profile__identity > .row .chip") ].map((chip) => chip.getBoundingClientRect())
        const out = [ ...document.querySelectorAll(".profile__identity > .row button") ]
          .find((button) => button.textContent.trim() === "Log out").getBoundingClientRect()
        return { out_top: out.top, out_left: out.left, first_left: chips[0].left,
                 chips_bottom: Math.max(...chips.map((chip) => chip.bottom)) }
      })()
    JS

    assert_operator box["out_top"], :>=, box["chips_bottom"], "Log out should sit under the last chip"
    assert_in_delta box["first_left"], box["out_left"], 1, "and at the left, with the chips"
  end

  # An iPhone on Display Zoom is 320px wide. The long button in the sharing
  # prompt and the Manage pill beside a status line ran out of the card there.
  # A Mac's Chrome will not go under 500px, so this only bites on CI.
  test "the sharing prompt's button and the Manage pill stay inside the card at 320px" do
    resize_to [ 320, 700 ]
    visit profile_path
    assert_selector ".sharing-prompt .pill"
    assert_selector ".source__manage-toggle"

    over = page.evaluate_script(<<~JS)
      (() => {
        const card = document.querySelector(".layout > .card").getBoundingClientRect()
        return [ ".sharing-prompt .pill", ".source__manage-toggle" ].map((selector) =>
          document.querySelector(selector).getBoundingClientRect().right - card.right)
      })()
    JS

    assert_operator over.max, :<=, 0.5, "a button runs #{over.max}px past the card"
  end

  # The rotate button was `confirm-twice` on a bare glyph: that controller
  # writes its question into a label target, a glyph declares none, so the first
  # press armed the row and said nothing at all (user report: "why i have to click on
  # refresh the token twice? ... you dont show any UI element saying click
  # again"). It asks the way a share row asks now — the question in place of the
  # button, with the way out beside it.
  test "the new password asks the way a share row asks, and Cancel takes it back" do
    with_a_passkey_in_the_browser do
      default_mode
      visit profile_path(manage: 1)

      assert_no_selector ".source-field__confirm", visible: true

      find("button[title='Give me a new password']").click

      assert_selector ".source-field__confirm", visible: true, text: "Replace it?"
      assert_selector ".source-field__confirm button", text: "Replace"
      # One question at a time: the glyph steps aside while it is up.
      assert_no_selector ".source-field__rotate [data-disclosure-target=swap]", visible: true
      assert_no_text "This is a new password."

      click_on "Cancel"

      assert_no_selector ".source-field__confirm", visible: true
      assert_selector "button[title='Give me a new password']", visible: true

      find("button[title='Give me a new password']").click
      within(".source-field__confirm") { click_on "Replace" }

      assert_text "This is a new password. Nothing uploads until it is in your app."
      assert_no_selector ".source-field__confirm", visible: true
    end
  end

  # A pill transitions its background, so the first frame after the click is
  # somewhere between the two colours. This waits for the one it lands on.
  def assert_settles(expected, selector, within: 2)
    deadline = Time.current + within
    sleep 0.05 while background_of(selector) != expected && Time.current < deadline

    assert_equal expected, background_of(selector)
  end

  def background_of(selector)
    page.evaluate_script(
      "getComputedStyle(document.querySelector(#{selector.to_json})).backgroundColor")
  end

  # The token's own value, resolved by the browser, so the test names the token
  # rather than a hex triple that could drift from it.
  def token_colour(name)
    page.evaluate_script(<<~JS)
      (() => { const probe = document.createElement("span");
        probe.style.color = "var(#{name})";
        document.body.append(probe);
        const colour = getComputedStyle(probe).color;
        probe.remove();
        return colour; })()
    JS
  end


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
    with_a_passkey_in_the_browser do
      default_mode

      visit profile_path(manage: 1)
      # Rotating asks first, like every other destructive button here.
      find("button[title='Give me a new password']").click
      within(".source-field__confirm") { click_on "Replace" }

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
