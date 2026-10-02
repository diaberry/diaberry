require "application_system_test_case"

# The one small control the composer needs (SPEC §8.9, §7.3).
class SharingSystemTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    UploadCredential.mint!(claimed: true)
    @user.update!(source_mode: "default", aid_app: "trio")
    already_on_a_phone
    sign_in_through_recovery
  end

  test "typing a name draws initials in the preview" do
    visit profile_path(add: "person")

    assert_selector ".share-composer__preview"
    assert_equal "", find(".share-composer__preview").text

    fill_in "share[name]", with: "Anna Molvik"

    preview = find(".share-composer__preview")
    assert_equal "AM", preview.text
    # The same palette the server would have chosen for that name.
    assert_includes preview[:class], Avatar.palette_class("Anna Molvik")
  end

  test "the JS twin and Avatar agree on initials and colour" do
    visit profile_path(add: "person")

    [ "Mum", "Anna Molvik", "jean-luc picard", "Dad" ].each do |name|
      fill_in "share[name]", with: name

      preview = find(".share-composer__preview")
      assert_equal Avatar.initials(name), preview.text, "initials for #{name}"
      assert_includes preview[:class], Avatar.palette_class(name), "colour for #{name}"
    end
  end

  # The circle is the design's: an empty tint one until there is a name, then
  # the initials in the palette colour — which used to be white letters on the
  # tint, because the preview's own background outranked the palette class and
  # sat below it in the stylesheet. It read as a picture that had not loaded.
  test "the circle fills with the palette colour, and keeps it while you type" do
    visit profile_path(add: "person")

    empty = find(".share-composer__preview")
    assert_equal "", empty.text
    tint = preview_background

    tones = "Anna Molvik".each_char.map do |character|
      find("#share-name").send_keys(character)
      find(".share-composer__preview")[:class][/who-[a-z]+/]
    end

    assert_equal 1, tones.compact.uniq.length,
                 "the colour changed under the person typing: #{tones.uniq.inspect}"
    assert_equal "AM", find(".share-composer__preview").text
    assert_not_equal tint, preview_background, "the circle is still the empty tint one"
  end

  # The photo used to show only after Make a link (issue #5). Now choosing one
  # puts it in the circle's place at once, read from the file in the browser,
  # and Remove puts the initials back — nothing is saved either way.
  test "a chosen photo shows at once, and Remove takes it away again" do
    visit profile_path(add: "person")
    fill_in "share[name]", with: "Anna Molvik"
    assert_no_selector "img.share-composer__picture", visible: :visible

    attach_file "share[photo]", readable_copy_of("app/assets/images/icon-512.png"), make_visible: true

    picture = find("img.share-composer__picture", visible: :visible)
    assert_match %r{\Adata:image/png;base64,}, picture[:src]
    assert_no_selector ".share-composer__preview", visible: :visible
    assert_equal 0, Share.count, "choosing a photo saved nothing"

    click_on "Remove"

    assert_no_selector "img.share-composer__picture", visible: :visible
    assert_equal "AM", find(".share-composer__preview").text
    assert_no_selector "button", text: "Remove", visible: :visible
  end

  # `file.type` is the OS guessing from the extension, and it is blank for
  # anything the OS has no mapping for. The preview used to gate on it, so a
  # picture the server saves happily — Active Storage sniffs the bytes — drew
  # nothing at all, and the circle filled in only after Make a link: issue #5
  # over again, reported as "makes me think it didn't go through".
  test "a picture the browser cannot name still shows at once" do
    unnamed = File.join(Dir.tmpdir, "diaberry-photo.unknown-to-the-os")
    FileUtils.cp(Rails.root.join("app/assets/images/icon-512.png"), unnamed)

    visit profile_path(add: "person")
    fill_in "share[name]", with: "Anna Molvik"
    attach_file "share[photo]", unnamed, make_visible: true

    assert_equal "", page.evaluate_script(
      "document.querySelector('input[name=\"share[photo]\"]').files[0].type"),
                 "the browser named this file after all, so the test proves nothing"

    picture = find("img.share-composer__picture", visible: :visible)
    assert_match %r{\Adata:}, picture[:src]
    assert_no_selector ".share-composer__preview", visible: :visible
    assert_no_selector "[data-share-composer-target=note]", visible: :visible
  end

  # What is left when the browser really cannot draw it — a phone's HEIC in a
  # browser that does not decode one. The initials come back and a line says
  # why, because an empty circle beside a Remove button reads as a lost photo.
  test "a picture the browser cannot draw says so, and keeps the initials" do
    broken = File.join(Dir.tmpdir, "diaberry-not-really.png")
    File.write(broken, "this is not a picture")

    visit profile_path(add: "person")
    fill_in "share[name]", with: "Anna Molvik"
    attach_file "share[photo]", broken, make_visible: true

    assert_selector "[data-share-composer-target=note]", visible: :visible,
                    text: "Your browser can't show this kind of picture"
    assert_no_selector "img.share-composer__picture", visible: :visible
    assert_equal "AM", find(".share-composer__preview").text
    assert_selector "button", text: "Remove", visible: :visible
  end

  # Opening the composer and cancelling it are this section's own business, so
  # the section is a frame and the page does not move for either (SPEC §8.9).
  test "opening the composer leaves the page where it was" do
    visit profile_path
    scroll_to find("a", text: "Add a person")
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 200, "the buttons should be well down the page"

    click_on "Add a person"

    assert_selector ".share-composer"
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 4
  end

  # From the temp directory, not the project: on macOS the browser is not
  # allowed to read the files under ~/Desktop, and the upload fails inside
  # Chrome with "the requested file could not be read".
  def readable_copy_of(path)
    copy = File.join(Dir.tmpdir, "diaberry-#{File.basename(path)}")
    FileUtils.cp(Rails.root.join(path), copy)
    copy
  end

  def preview_background
    page.evaluate_script(
      "getComputedStyle(document.querySelector('.share-composer__preview')).backgroundColor")
  end

  test "picking an icon changes the placeholder" do
    visit profile_path(add: "device")

    assert_equal "Kitchen display", find("input[name='share[name]']")[:placeholder]

    find("label[for=icon-watch]").click

    assert_equal "Smartwatch", find("input[name='share[name]']")[:placeholder]
  end

  test "Make a link is disabled until a name is typed" do
    visit profile_path(add: "device")

    assert find(".share-composer input[type=submit]").disabled?

    fill_in "share[name]", with: "Kitchen display"
    assert_not find(".share-composer input[type=submit]").disabled?

    fill_in "share[name]", with: "   "
    assert find(".share-composer input[type=submit]").disabled?, "whitespace is not a name"
  end

  # The question replaces the row's own buttons and Cancel puts them back — both
  # of them, cross included. The cross used to come back blank: `disclosure`
  # wrote its empty label over the glyph, so the row lost its ✕ until the page
  # was reloaded.
  test "the cross on a live row asks, and Cancel gives the row back whole" do
    share, = Share.mint!(name: "Mum", kind: "person")
    share.fetched!

    visit profile_path

    assert_no_selector ".share-row__confirm", visible: true
    assert_selector ".share-row__remove svg"

    find(".share-row__remove").click

    assert_selector ".share-row__confirm", visible: true, text: "Turn this link off?"
    # One question at a time: the row's own buttons are not offering anything
    # underneath it.
    assert_no_selector ".share-row__actions", visible: true

    click_on "Cancel"

    assert_no_selector ".share-row__confirm", visible: true
    assert_selector ".share-row__actions", visible: true
    assert_selector ".share-row__remove svg" # the cross came back blank if not
    assert_equal 1, Share.count
  end

  # The same, on a row that has a button beside its cross.
  test "a row's action steps aside while the question is up" do
    Share.mint!(name: "Kitchen tablet", kind: "device", icon: "tablet")

    visit profile_path

    assert_selector "a.pill", text: "See the address again"

    find(".share-row__remove").click

    assert_no_selector "a.pill", text: "See the address again"

    click_on "Cancel"

    assert_selector "a.pill", text: "See the address again"
  end

  # A phone held sideways is 390 px tall with the chrome on top of that, and a
  # dialog centred in it puts its own close button off the screen.
  test "the panel scrolls on a short viewport and its close button is reachable" do
    share, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")

    resize_to(PHONE_SIDEWAYS)
    visit profile_path(panel: share.id)

    assert_selector ".share-panel__title", text: "Set up Kitchen display"
    close = find("a.dialog__close")
    assert_operator close.rect.y, :>=, 0, "the close button is on the screen"

    close.click

    assert_no_selector ".share-panel"
  end

  # The invite is a URL somebody has to be able to read, and the panel's fields
  # were built out of `.source-field` — the Nightscout card's three-column grid,
  # whose first column is 74px wide. With no label to put in it the address
  # landed there and ellipsised to "localh…", with the Copy button stranded in
  # the 1fr column beside it (user report: "all screens are broken").
  test "the invite link is a block wide enough to read the whole address" do
    share, = Share.mint!(name: "Mum", kind: "person")

    visit profile_path(panel: share.id)

    value = find(".share-panel .share-field__value")
    copy = find(".share-panel .share-field__row .pill")

    assert_operator value.rect.width, :>, copy.rect.width * 2,
                    "the field is narrower than twice its Copy button"
    assert_operator value.rect.width, :>=, 200, "the design's own minimum for this field"
    # Nothing clipped: the whole address is on screen, not the first 74px of it.
    assert_equal 0, page.evaluate_script(<<~JS)
      (() => { const e = document.querySelector(".share-panel .share-field__value");
        return Math.max(0, e.scrollWidth - e.clientWidth); })()
    JS
    assert_includes value.text, "/i/"
  end

  # 32px of padding and a 440 card, which is what the design draws. The panel
  # had neither, so every line in it ran to the card's own edge.
  test "the panel is the design's card, padded" do
    share, = Share.mint!(name: "Mum", kind: "person")

    visit profile_path(panel: share.id)

    panel = find(".share-panel")
    assert_in_delta 440, panel.rect.width, 1
    assert_equal "32px", page.evaluate_script(
      "getComputedStyle(document.querySelector('.share-panel')).paddingLeft")
    assert_operator find(".share-panel__title").rect.x - panel.rect.x, :>=, 24
  end

  # `showModal()` focuses the first focusable thing inside a dialog, which put a
  # focus ring around the ✕ every time the panel opened. The panel itself takes
  # the focus instead: a screen reader still lands at the top of it.
  test "opening the panel does not put a ring on its close button" do
    share, = Share.mint!(name: "Mum", kind: "person")

    visit profile_path(panel: share.id)

    assert_selector ".share-panel"
    assert_equal "share-panel", page.evaluate_script(
      "document.activeElement.classList.contains('share-panel') ? 'share-panel' : " \
      "document.activeElement.className")
    assert_equal 0, page.evaluate_script(
      "document.querySelectorAll('.share-panel__close:focus-visible').length")
  end

  # One row, the design's: the circle (or the four device tiles), the field and
  # Make a link on one line, capped at 560. The tiles used to sit on a row of
  # their own above the label.
  test "the composer is one row, tiles and all" do
    visit profile_path(add: "device")

    row = find(".share-composer__row")
    assert_operator row.rect.width, :<=, 560

    middles = [ ".share-composer__icons", "#share-name", ".share-composer input[type=submit]" ]
                 .map { find(it).rect.then { |r| (r.y + r.height / 2).round } }
    # Centred on each other to within a pixel: the tiles are 42 and the field 41.
    assert_operator middles.max - middles.min, :<=, 2, "not on one line: #{middles.inspect}"
  end

  # And the hairline over it, which is how the design says "this is the next row
  # of that list" rather than "this is a new screen".
  test "the composer sits under a rule, beside its Cancel" do
    Share.mint!(name: "Mum", kind: "person")

    visit profile_path(add: "person")

    assert_equal "1px", page.evaluate_script(
      "getComputedStyle(document.querySelector('.share-composer')).borderTopWidth")

    title = find(".share-composer__title")
    cancel = find(".share-composer__head a", text: "Cancel")
    assert_operator cancel.rect.x - (title.rect.x + title.rect.width), :<, 24,
                    "Cancel is not beside the title"
  end

  # The setup half swaps inside the dialog. *Set it up from another device* and
  # the QR/Link switch were whole-page visits, so the dialog was torn down and
  # built again — user report: "I get screen blink with no animation".
  test "the setup view swaps inside the panel instead of rebuilding it" do
    share, = Share.mint!(name: "Spare phone", kind: "device", icon: "phone")

    visit profile_path(panel: share.id)
    # A mark the server never writes: it survives a frame swap and cannot
    # survive the dialog being rendered again.
    page.execute_script("document.querySelector('.share-panel').dataset.mark = 'kept'")
    fields = find(".share-panel__frame").rect.height

    click_on "Set it up from another device"

    assert_selector ".share-qr"
    assert_equal "kept", find(".share-panel")["data-mark"], "the dialog was rebuilt"
    # The height it folded between, which is why the fold is measured at all.
    assert_not_equal fields.round, find(".share-panel__frame").rect.height.round
    # And the arriving view fades in on the way, which is the rule's whole
    # mechanism: a CSS animation runs when a matching element is inserted.
    assert_equal "om-fade", page.evaluate_script(
      "getComputedStyle(document.querySelector('.share-panel__qr')).animationName")
    # Nothing about this section touches the address bar: it is all fetched into
    # frames, and a URL that remembered a dialog you have closed would reopen it
    # on the next reload.
    assert_equal profile_path(panel: share.id), URI.parse(page.current_url).request_uri

    click_on "Link"

    assert_selector ".share-field__value", text: %r{/d/}
    assert_equal "kept", find(".share-panel")["data-mark"], "the dialog was rebuilt"
    assert_equal profile_path(panel: share.id), URI.parse(page.current_url).request_uri

    click_on "Hide this"

    assert_selector ".share-field__label", text: "Address"
    assert_equal "kept", find(".share-panel")["data-mark"], "the dialog was rebuilt"
  end

  # The panel is rendered inside the section's frame, so the answer to *Make a
  # link* arrives without a page visit. It used to break out to `_top`, and the
  # redirect that carried the new share's id was a different URL from the one
  # the composer was on — so Turbo did what it does with an advance visit and
  # put the viewport back at the top of the page.
  test "making a link leaves the page where it was, either kind" do
    [ [ "Add a device", "Spare phone", "Set up Spare phone" ],
      [ "Add a person", "Mum", "Send Mum an invite" ] ].each do |button, name, title|
      visit profile_path

      scroll_to find("a", text: button)
      click_on button
      assert_selector ".share-composer"

      fill_in "share[name]", with: name
      before = page.evaluate_script("Math.round(window.scrollY)")
      assert_operator before, :>, 200, "the composer should be well down the page"

      click_on "Make a link"

      assert_selector ".share-panel__title", text: title
      assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 4, button
      assert_equal profile_path, URI.parse(page.current_url).request_uri

      # And closing it leaves the page there too, rather than coming back to an
      # anchor by way of a whole-page render.
      find("a.dialog__close").click

      assert_no_selector ".share-panel"
      assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 4, button
    end
  end

  # The row's own action answers with the same panel, in the same frame.
  test "a row's action opens the panel without moving the page" do
    Share.mint!(name: "Kitchen tablet", kind: "device", icon: "tablet")

    visit profile_path
    scroll_to find("a.pill", text: "See the address again")
    before = page.evaluate_script("Math.round(window.scrollY)")

    click_on "See the address again"

    assert_selector ".share-panel__title", text: "Set up Kitchen tablet"
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 4
  end

  # A phone has no room for a pill beside the name, and under it every row was
  # three lines tall. The action is the one item of a ⋯ menu, left of the ✕.
  test "on a phone the row's action is in a menu beside the cross, and a wider screen keeps its pill" do
    Share.mint!(name: "Mum", kind: "person")
    Share.mint!(name: "Kitchen tablet", kind: "device", icon: "tablet").first.fetched!

    resize_to PHONE
    visit profile_path

    assert_no_selector ".share-row .pill", visible: true
    # Only the row that has an action has a menu.
    assert_selector ".share-row__more", count: 1, visible: true
    row = find(".share-row", text: "Mum")
    dots = row.find(".more-button").rect
    cross = row.find(".share-row__remove").rect
    assert_in_delta dots.y, cross.y, 3, "the dots and the cross are on one line"
    assert_operator dots.x + dots.width, :<=, cross.x, "the dots are left of the cross"
    assert_in_delta cross.x + cross.width, find(".share-row", text: "Kitchen tablet").find(".share-row__remove").rect.then { it.x + it.width }, 1,
                    "the cross is at the same place on every row"

    row.find(".more-button").click
    assert_selector ".share-row .menu__list [role=menuitem]", text: "Send the invite again"
    assert_equal "true", row.find(".more-button")["aria-expanded"]

    find(".menu__list [role=menuitem]", text: "Send the invite again").click
    assert_selector ".share-panel__title", text: "Send Mum an invite"

    resize_to DESKTOP
    visit profile_path
    assert_selector ".share-row a.pill", text: "Send the invite again"
    assert_no_selector ".share-row__more", visible: true
  end

  test "a menu closes on a tap anywhere else and keeps the row's height" do
    Share.mint!(name: "Mum", kind: "person")

    resize_to PHONE
    visit profile_path
    row = find(".share-row", text: "Mum")
    height = row.rect.height

    row.find(".more-button").click
    assert_selector ".menu__list", visible: true
    assert_in_delta height, row.rect.height, 1, "opening the menu moved the rows below it"

    find(".share-row__name", text: "Mum").click
    assert_no_selector ".menu__list", visible: true
  end
end
