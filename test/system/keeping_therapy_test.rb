require "application_system_test_case"

# The sheet the user keeps by hand, in a browser (SPEC §8.11.2).
class KeepingTherapyTest < ApplicationSystemTestCase
  setup do
    @user = create_user(aid_app: "trio")
    Current.user = @user
    Tag.seed_library!
    enrol_a_second_device
    sign_in_through_recovery
  end

  test "the tab opens the sheet, with every section shut" do
    visit diary_path

    click_on "Therapy"

    assert_selector ".page-title", text: "How my Trio is set up right now"
    assert_selector ".th-section", count: 5
    assert_no_selector ".th-row"
    assert_selector ".th-section__count", text: "9 to write down"
  end

  # ~55 rows on a Trio sheet, so one section open at a time: two open made the
  # page unreadable, and every row is still one tap away.
  test "opening a section closes the one that was open" do
    visit therapy_path

    find(".th-section__head", text: "Therapy").click

    assert_selector ".th-section.is-open", count: 1
    assert_selector ".th-row__name", text: "Basal Rates"

    find(".th-section__head", text: "Algorithm").click

    assert_selector ".th-section.is-open", count: 1
    assert_selector ".th-row__name", text: "Autosens Max"
    assert_no_selector ".th-row__name", text: "Basal Rates"
  end

  test "tapping an open section's own header shuts it" do
    visit therapy_path(section: "devices")
    assert_selector ".th-row__name", text: "Insulin Pump"

    find(".th-section.is-open .th-section__head").click

    assert_no_selector ".th-section.is-open"
    assert_no_selector ".th-row"
  end

  test "the settings most people never touch stay folded until asked for" do
    visit therapy_path(section: "algo")

    assert_selector ".th-group__note", text: "Most users do not need to adjust these."
    assert_no_selector ".th-row__name", text: "SMB Delivery Ratio"

    # The caption is uppercased in CSS, so that is what the browser reads out.
    find(".th-group__fold", text: /additionals/i).click

    assert_selector ".th-row__name", text: "SMB Delivery Ratio"

    find(".th-group__fold", text: /additionals/i).click

    assert_no_selector ".th-row__name", text: "SMB Delivery Ratio"
  end

  # A row's top hairline goes when it is hovered and when the row above it is
  # hovered — without it, hover cuts a line through the middle of the
  # highlighted area, which is the bug the rule exists for.
  test "hovering a row clears the hairlines around it" do
    visit therapy_path(section: "algo")

    rows = all(".th-row")
    rows[2].hover

    borders = page.evaluate_script(<<~JS)
      (() => {
        const rows = [...document.querySelectorAll(".th-row")]
        return rows.slice(0, 5).map((r) => getComputedStyle(r).borderTopColor)
      })()
    JS

    transparent = "rgba(0, 0, 0, 0)"
    assert_equal transparent, borders[0], "the first row never has one"
    assert_not_equal transparent, borders[1], "two rows above the pointer keeps its line"
    assert_equal transparent, borders[2], "the hovered row loses its own"
    assert_equal transparent, borders[3], "and so does the row under it"
    assert_not_equal transparent, borders[4]
  end

  test "a row is 44px tall and reads name then value then a chevron" do
    visit therapy_path(section: "algo")

    measured = page.evaluate_script(<<~JS)
      (() => {
        const tap = document.querySelector(".th-row__tap")
        const box = tap.getBoundingClientRect()
        const name = tap.querySelector(".th-row__name")
        const value = tap.querySelector(".th-row__value")
        return { height: Math.round(box.height),
                 nameSize: getComputedStyle(name).fontSize,
                 align: getComputedStyle(value).textAlign,
                 nameLeft: name.getBoundingClientRect().left,
                 valueLeft: value.getBoundingClientRect().left }
      })()
    JS

    assert_operator measured["height"], :>=, 44
    assert_equal "15.5px", measured["nameSize"]
    assert_equal "right", measured["align"]
    assert_operator measured["valueLeft"], :>, measured["nameLeft"]
  end

  # Six settings are "a toggle, and if on, these fields apply". The child is
  # indented 22px and a shade quieter, so the pair reads as one thing.
  test "a child row is indented and quieter than the toggle it belongs to" do
    visit therapy_path(section: "algo")

    measured = page.evaluate_script(<<~JS)
      (() => {
        const rows = [...document.querySelectorAll(".th-row")]
        const named = (text) => rows
          .find((r) => r.querySelector(".th-row__name").textContent.trim() === text)
          .querySelector(".th-row__name")
        const parent = named("Enable SMB With High Glucose")
        const child = named("High Glucose Target")
        return { parentPad: getComputedStyle(parent).paddingLeft,
                 childPad: getComputedStyle(child).paddingLeft,
                 parentColor: getComputedStyle(parent).color,
                 childColor: getComputedStyle(child).color }
      })()
    JS

    assert_equal "0px", measured["parentPad"], "the toggle itself is not indented"
    assert_equal "22px", measured["childPad"]
    assert_not_equal measured["parentColor"], measured["childColor"]
  end

  # Sidecar mode never learns what is behind the Nightscout it reads, so there
  # is nothing honest to keep a settings sheet of.
  test "a Sidecar user is never offered the tab" do
    @user.update!(aid_app: nil, source_mode: "sidecar")

    visit diary_path

    assert_selector ".tabs a", count: 4
    assert_no_link "Therapy"

    visit therapy_path

    assert_selector ".tabs a", count: 4
    assert_no_selector ".th-sheet"
    assert_no_selector ".page-title", text: /How my/
  end
end
