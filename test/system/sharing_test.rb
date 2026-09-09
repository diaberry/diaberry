require "application_system_test_case"

# The one small control the composer needs (SPEC §8.9, §7.3).
class SharingSystemTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    UploadCredential.mint!(claimed: true)
    @user.update!(source_mode: "default", aid_app: "trio")
    enrol_a_second_device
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
    assert_equal "✕", find(".share-row__remove").text

    find(".share-row__remove").click

    assert_selector ".share-row__confirm", visible: true, text: "Turn this link off?"
    # One question at a time: the row's own buttons are not offering anything
    # underneath it.
    assert_no_selector ".share-row__actions", visible: true

    click_on "Cancel"

    assert_no_selector ".share-row__confirm", visible: true
    assert_selector ".share-row__actions", visible: true
    assert_equal "✕", find(".share-row__remove").text, "the cross came back blank"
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
end
