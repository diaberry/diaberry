require "application_system_test_case"

# The sheet the user keeps by hand, in a browser (SPEC §8.11.2).
class KeepingTherapyTest < ApplicationSystemTestCase
  setup do
    @user = create_user(aid_app: "trio")
    Current.user = @user
    Tag.seed_library!
    already_on_a_phone
    sign_in_through_recovery
  end

  test "the tab opens the sheet, with every section shut" do
    visit diary_path

    # Turbo can paint a cached diary from an earlier test for an instant, and a
    # cached strip has no Therapy tab on it. Wait for this page's own strip
    # before clicking, or the click lands on the preview and finds nothing.
    assert_selector ".tabs a", text: "Therapy"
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

    # The rows arriving is not the section having finished arriving: the panel
    # unfolds, and the next header travels 363px down the page while it does.
    # Selenium resolves an element, works out where to press, and presses —
    # anything still moving in between takes the target out from under the
    # press, and the press lands on a row instead. A laptop finishes the fold
    # before the press is dispatched and a loaded CI runner does not, which is
    # this test failing on CI and nowhere else.
    settle_motion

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

  # Some settings are "a toggle, and if on, these fields apply". The child is
  # indented 22px and a shade quieter, so the pair reads as one thing.
  test "a child row is indented and quieter than the toggle it belongs to" do
    Therapy::Sheet.current.setting("algo/disf").update!(data: true)
    visit therapy_path(section: "algo")

    measured = page.evaluate_script(<<~JS)
      (() => {
        const rows = [...document.querySelectorAll(".th-row")]
        const named = (text) => rows
          .find((r) => r.querySelector(".th-row__name").textContent.trim() === text)
          .querySelector(".th-row__name")
        const parent = named("Dynamic ISF")
        const child = named("Sigmoid or Logarithmic")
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

  # A shipped value and a written one used to differ by one shade of ink, and
  # nothing on the page said so (user report: "i cannot even recognise whats grey
  # and whats not"). The row says where its number came from, in words, after
  # the value — and it is a label rather than a task, so the only thing that
  # takes it away is the number becoming the user's.
  test "a row the app shipped says so, and stops once the value is the user's" do
    visit therapy_path(section: "devices")

    assert_selector ".th-row__from", count: 1, text: "Trio's"
    row = find(".th-row", text: "Smooth Glucose Value")
    assert_equal "Off", row.find(".th-row__value").text
    # After the value, not before the name: the eye is already in that column.
    assert_operator row.find(".th-row__from").rect.x, :>, row.find(".th-row__value").rect.x

    click_on "Smooth Glucose Value matches"

    assert_no_selector ".th-row__from"
    assert_equal "Off", find(".th-row", text: "Smooth Glucose Value").find(".th-row__value").text
    assert_equal "own", Therapy::Sheet.current.setting("devices/smooth").state
  end

  # ---- the change sheet (SPEC §8.11.3) ---------------------------------

  def start_tracking
    Therapy::Sheet.current.update!(started_on: Date.current)
  end

  def write_down(key, data, changed_on: nil)
    Therapy::Sheet.current.setting(key)
      .update!(state: "own", data: data, changed_on: changed_on)
  end

  test "tapping a row opens the sheet in place of it, with the old value struck through" do
    visit therapy_path(section: "algo")

    find(".th-row__tap", text: "Autosens Max").click

    assert_selector ".th-sheet-open"
    assert_selector ".th-open__name", text: "Autosens Max"
    assert_selector ".th-open__was", text: "120%"
    assert_selector ".th-open__hint", text: "Trio's default, not yours yet"
    # In place of the row, not over it: the tap target is gone.
    assert_no_selector ".th-row.is-open .th-row__tap"
    assert_selector ".th-row.is-open", count: 1
  end

  test "a row nobody has written down says so instead of showing a dash" do
    visit therapy_path(section: "devices", open: "devices/pump")

    assert_selector ".th-open__was", text: "not written down"
  end

  test "a row with a history says when it last changed" do
    write_down("algo/asmax", 1.4, changed_on: Date.new(2026, 7, 20))

    visit therapy_path(section: "algo", open: "algo/asmax")

    assert_selector ".th-open__hint", text: "since 20 Jul"
    assert_no_selector ".th-open__hint", text: "not yours yet"
  end

  # Two gates, and both are needed. Valid is "is the input well-formed"; dirty
  # is "is this different from what was there" — which closes a real hole.
  test "Save stays inert until the value is actually different" do
    visit therapy_path(section: "algo", open: "algo/asmax")

    assert_selector ".th-open__save--idle", visible: true
    assert_no_selector "[data-therapy-editor-target='save']", visible: true

    find(".th-step__nudge", text: "＋").click

    assert_selector "[data-therapy-editor-target='save']", visible: true
    assert_no_selector ".th-open__save--idle", visible: true

    # And back where it started is not a change again.
    find(".th-step__nudge", text: "−").click

    assert_selector ".th-open__save--idle", visible: true
  end

  test "the stepper moves by the row's own step and stops at its bounds" do
    visit therapy_path(section: "algo", open: "algo/asmax")

    field = find(".th-step__input")
    assert_equal "120", field.value

    find(".th-step__nudge", text: "＋").click
    assert_equal "125", find(".th-step__input").value

    # Autosens Max tops out at 200 %, and no amount of pressing goes past it.
    25.times { find(".th-step__nudge", text: "＋").click }
    assert_equal "200", find(".th-step__input").value

    40.times { find(".th-step__nudge", text: "−").click }
    assert_equal "50", find(".th-step__input").value, "and it stops at the bottom too"
  end

  test "a number outside the row's bounds cannot be saved" do
    visit therapy_path(section: "algo", open: "algo/asmax")

    find(".th-step__input").set("900")

    # 900 is past Autosens Max's ceiling of 200.
    assert_selector ".th-open__save--idle", visible: true

    find(".th-step__input").set("150")
    assert_selector "[data-therapy-editor-target='save']", visible: true
  end

  # And it says why, the way the first-run button's note says why that one is
  # grey (§8.11.6). A grey button with nothing on screen explaining it is the
  # one thing in this sheet that reads as broken (user report: "shouldn't we say
  # something somewhere? so the user wouldn't be this is broken").
  test "a grey Save says what the row will take" do
    visit therapy_path(section: "algo", open: "algo/asmax")

    assert_no_selector ".th-open__bounds", visible: true, wait: 1

    find(".th-step__input").set("900")
    assert_selector ".th-open__bounds", text: "Between 50 and 200%, in steps of 5."

    find(".th-step__input").set("150")
    assert_no_selector ".th-open__bounds", visible: true
  end

  # The same sentence before you get it wrong as after: on a row nobody has
  # written down the field is empty, which is already a reason the button is
  # grey, so the line is standing there as the hint.
  test "a blank row says what it wants before anything is typed" do
    visit therapy_path(section: "therapy", open: "therapy/maxbasal")

    assert_selector ".th-open__was", text: "not written down"
    assert_selector ".th-open__bounds", text: "Between 0.5 and 30.0 U/hr, in steps of 0.5."
  end

  # You cannot pick what you already have: the current option is not among the
  # chips at all (Therapy.md §5).
  test "the option already chosen is not offered" do
    write_down("devices/insulintype", "Fiasp")

    visit therapy_path(section: "devices", open: "devices/insulintype")

    assert_selector ".th-open__chips .chip", text: "Lyumjev"
    assert_selector ".th-open__chips .chip", text: "Other…"
    assert_no_selector ".th-open__chips .chip", text: "Fiasp"
  end

  test "Other… reveals a field that says whose words to use" do
    visit therapy_path(section: "devices", open: "devices/pump")

    assert_no_selector ".th-open__other", visible: true

    find(".chip", text: "Other…").click

    field = find(".th-open__other")
    assert_equal "Type it as Trio calls it", field["placeholder"]
    field.fill_in with: "Omnipod 5"
    assert_selector "[data-therapy-editor-target='save']", visible: true
  end

  # A toggle keeps both states: one stuck on a single state reads as broken.
  test "a toggle shows both states and only a real flip is a change" do
    visit therapy_path(section: "devices", open: "devices/smooth")

    assert_selector ".th-toggle__label", text: "Off"
    assert_selector ".th-open__save--idle", visible: true

    find(".th-toggle").click

    assert_selector ".th-toggle__label", text: "On"
    assert_selector "[data-therapy-editor-target='save']", visible: true
  end

  def open_an_adjustments_target
    preset = Therapy::Sheet.current.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(preset)
    visit therapy_path(section: "adjust", open: preset.setting_key("target"))
    preset
  end

  test "a toggle with a number under it shows the number only when it is on" do
    open_an_adjustments_target

    assert_no_selector ".th-open__revealed", visible: true

    find(".th-toggle").click

    assert_selector ".th-open__revealed", visible: true
    assert_equal "6.0", find(".th-open__revealed .th-step__input").value
  end

  # An Override target that is turned on and saved has to land, with the number
  # it was turned on at.
  test "an Override target turned on saves, with its glucose" do
    preset = open_an_adjustments_target

    find(".th-toggle").click
    find(".th-open__revealed .th-step__input").set("7.5")
    find(".th-open__revealed .th-step__input").native.send_keys(:tab)
    click_on "Save"

    assert_selector ".th-row__value", text: "On · 7.5 mmol/L"
    assert_equal({ "on" => true, "val" => 135 },
                 Therapy::Sheet.current.setting(preset.setting_key("target")).data)
  end

  # Eleven rows a preset and a dozen presets was a page to scroll for the one
  # wanted. Each is a fold now, shut until asked for, one open at a time.
  test "presets are shut until asked for, and a row inside one edits and saves in place" do
    sheet = Therapy::Sheet.current
    sheet.presets.create!(kind: "adjustment", name: "Sleep", position: 0)
         .tap { Therapy::Seed.fill_preset(it) }
    sheet.presets.create!(kind: "temp_target", name: "Walk", position: 1)
         .tap { Therapy::Seed.fill_preset(it) }

    visit therapy_path(section: "adjust")
    assert_selector ".th-group__caption", count: 2
    assert_selector ".th-group__note", text: "100% · Indefinite"
    assert_no_selector ".th-row"

    find(".th-group__fold", text: /sleep/i).click
    assert_selector ".th-row", count: 6

    # Opening another shuts the first: never both, or the page is long again.
    find(".th-group__fold", text: /walk/i).click
    assert_selector ".th-row", count: 2
    assert_selector ".th-row__name", text: "Target Glucose"

    # A duration is hours and minutes, each with its own ＋: five more minutes.
    find(".th-row__tap", text: "Duration").click
    find("button[aria-label='More minutes']").click
    click_on "Save"

    assert_selector ".th-row__value", text: "1 h 5 m"
    assert_selector ".th-row", count: 2, wait: 3

    # Open, the caption row leaves its summary to the rows; shut, it is back
    # with the change in it.
    assert_no_selector ".th-group__note", text: "1 h 5 m"
    find(".th-group__fold", text: /walk/i).click
    assert_no_selector ".th-row"
    assert_selector ".th-group__note", text: "8.0 mmol/L · 1 h 5 m"
  end

  # A fold used to shut the moment a row inside it was tapped, and took the
  # editor with it — so nothing under Additionals could be changed.
  test "a setting inside Additionals opens, saves, and leaves Additionals open" do
    visit therapy_path(section: "algo")
    find(".th-group__fold", text: /additionals/i).click
    find(".th-row__tap", text: "Max Daily Safety Multiplier").click

    assert_selector ".th-open__name", text: "Max Daily Safety Multiplier"
    find(".th-step__nudge", text: "＋").click
    click_on "Save"

    assert_selector ".th-row__value", text: "310%"
    assert_selector ".th-row__name", text: "Current Basal Safety Multiplier"
    assert_equal 3.1, Therapy::Sheet.current.setting("algo/mdsm").data
  end

  # The Add Override form's own answers: a list that is Trio's to give, and
  # the hours of a scheduled pause.
  test "an adjustment's choice and its pause hours save from the sheet" do
    preset = Therapy::Sheet.current.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(preset)
    value = ->(id) { Therapy::Sheet.current.setting(preset.setting_key(id)).data }

    visit therapy_path(section: "adjust", open: preset.setting_key("smb"))
    assert_selector ".chip", text: "Disable on Schedule"
    assert_no_selector ".chip", text: "Other…"
    # The hours mean nothing until the schedule is picked, so they are not there.
    assert_no_selector ".th-row__name", text: "Disable SMBs From"
    find(".chip", text: "Disable on Schedule").click
    click_on "Save"
    assert_selector ".th-row__value", text: "Disable on Schedule"
    assert_selector ".th-row__name", text: "Disable SMBs From"
    assert_selector ".th-row__name", text: "Disable SMBs To"

    visit therapy_path(section: "adjust", open: preset.setting_key("smbfrom"))
    find("select[name=value]").select("10 pm")
    click_on "Save"
    assert_selector ".th-row__value", text: "10 pm"

    assert_equal [ "Disable on Schedule", 22 ], [ value.("smb"), value.("smbfrom") ]
  end

  # A length of time is two boxes, hours and minutes, and an empty one is zero
  # (SPEC §8.11.3). Seven hours is a 7, not 420.
  DURATION_HOURS = ".th-duration [data-duration-target=hours]".freeze
  DURATION_MINUTES = ".th-duration [data-duration-target=minutes]".freeze

  def a_walk_preset
    Therapy::Sheet.current.presets.create!(kind: "temp_target", name: "Walk").tap do |preset|
      Therapy::Seed.fill_preset(preset)
    end
  end

  test "a duration is typed as hours and minutes, and an empty box is zero" do
    duration = a_walk_preset.setting_key("dur")
    saved = -> { Therapy::Sheet.current.setting(duration).data }

    # A new temp target runs for an hour: one hour, and no minutes written.
    visit therapy_path(section: "adjust", open: duration)
    assert_equal [ "1", "" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]

    find(DURATION_HOURS).set("7")
    click_on "Save"
    assert_selector ".th-row__value", text: "7 h"
    assert_equal 420, saved.call

    visit therapy_path(section: "adjust", open: duration)
    assert_equal [ "7", "" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]
    find(DURATION_HOURS).set("")
    find(DURATION_MINUTES).set("30")
    click_on "Save"
    assert_selector ".th-row__value", text: "30 m"
    assert_equal 30, saved.call

    visit therapy_path(section: "adjust", open: duration)
    assert_equal [ "", "30" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]
    find(DURATION_HOURS).set("2")
    click_on "Save"
    assert_selector ".th-row__value", text: "2 h 30 m"
    assert_equal 150, saved.call
  end

  test "ninety minutes becomes an hour and a half when the box is left" do
    duration = a_walk_preset.setting_key("dur")

    visit therapy_path(section: "adjust", open: duration)
    find(DURATION_HOURS).set("")
    find(DURATION_MINUTES).set("90")
    # Not while typing: it stays what was typed until the box is left.
    assert_equal "90", find(DURATION_MINUTES).value
    find(DURATION_HOURS).click

    assert_equal [ "1", "30" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]
    click_on "Save"
    assert_selector ".th-row__value", text: "1 h 30 m"
    assert_equal 90, Therapy::Sheet.current.setting(duration).data
  end

  test "the minutes buttons carry into the hour and borrow from it" do
    duration = a_walk_preset.setting_key("dur")

    visit therapy_path(section: "adjust", open: duration)
    find("button[aria-label='Fewer minutes']").click
    assert_equal [ "", "55" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]

    find("button[aria-label='More minutes']").click
    assert_equal [ "1", "" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]
    # Back where it started is not a change.
    assert_selector ".th-open__save--idle", visible: true

    find("button[aria-label='More hours']").click
    assert_equal [ "2", "" ], [ find(DURATION_HOURS).value, find(DURATION_MINUTES).value ]
    click_on "Save"
    assert_selector ".th-row__value", text: "2 h"
    assert_equal 120, Therapy::Sheet.current.setting(duration).data
  end

  test "a duration with nothing in either box, or below the shortest, cannot be saved" do
    duration = a_walk_preset.setting_key("dur")

    visit therapy_path(section: "adjust", open: duration)
    find(DURATION_HOURS).set("")
    assert_selector ".th-open__save--idle", visible: true
    assert_selector ".th-open__bounds", text: "Between 5 m and 23 h 55 m", visible: true

    # Not on the step: Trio's minutes go by fives.
    find(DURATION_MINUTES).set("7")
    assert_selector ".th-open__save--idle", visible: true

    find(DURATION_MINUTES).set("10")
    assert_no_selector ".th-open__save--idle", visible: true
    assert_no_selector ".th-open__bounds", visible: true
  end

  # Trio's Weighted Average of TDD is a per cent with no switch on it.
  test "Weighted Average of TDD is a plain per cent that saves" do
    Therapy::Sheet.current.setting("algo/disf").update!(data: true)
    visit therapy_path(section: "algo", open: "algo/wtdd")

    assert_no_selector ".th-toggle"
    assert_equal "35", find(".th-step__input").value
    assert_selector ".th-step__unit", text: "%"

    find(".th-step__nudge", text: "＋").click
    click_on "Save"

    assert_selector ".th-row__value", text: "40%"
    assert_equal 0.4, Therapy::Sheet.current.setting("algo/wtdd").data
  end

  # The day is a circle: the two rows that share a boundary always agree, so
  # there are no gaps and no overlaps.
  # The times were an `<input type="time">` once, which Capybara typed into a
  # segment at a time and which on CI landed a value the editor never heard
  # about. They are a half-hour `<select>` now (SPEC §8.11.3), and the value
  # and the event, explicitly, still say exactly what is being tested.
  def retime(field, value)
    page.execute_script(
      "arguments[0].value = arguments[1];" \
      "arguments[0].dispatchEvent(new Event('change', { bubbles: true }));",
      field, value
    )
  end

  test "editing a segment's end moves the next segment's start" do
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 },
                                  { "t" => "06:00", "v" => 0.85 },
                                  { "t" => "12:30", "v" => 0.8 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")

    assert_selector ".th-sched__step", count: 3
    # The last segment's end is the first segment's start.
    assert_equal "00:00", all(".th-sched__step").last.find("[aria-label='To']").value

    retime(all(".th-sched__step").first.find("[aria-label='To']"), "07:30")

    # The save button appearing is the editor's own signal that it handled the
    # change: `boundary()` writes the next step's start and *then* refreshes.
    # `assert_equal` on a value does not retry — Capybara only waits for its
    # own matchers — so reading the sibling first is a race, and one this test
    # lost on CI while passing locally every time.
    assert_selector "[data-therapy-editor-target='save']", visible: true
    assert_equal "07:30", all(".th-sched__step")[1].find("[aria-label='From']").value
  end

  test "moving a start moves the boundary it shares" do
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 },
                                  { "t" => "06:00", "v" => 0.85 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")
    # `all` takes what is there rather than waiting for it, so the count comes
    # first or a slow render reads as an empty schedule.
    assert_selector ".th-sched__step", count: 2

    retime(all(".th-sched__step")[1].find("[aria-label='From']"), "08:00")

    # As above: wait for the editor to have reacted before reading a value.
    assert_selector "[data-therapy-editor-target='save']", visible: true
    assert_equal "08:00", all(".th-sched__step").first.find("[aria-label='To']").value
  end

  # ---- the half-hour picker (SPEC §8.11.3, §4.9) -------------------------

  # The worst thing the picker could do: a start the list does not offer would
  # show as the first option, submit as it, and save a basal nobody touched.
  test "a stored start off the half hour is kept, and opening it changes nothing" do
    start_tracking
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 },
                                  { "t" => "07:15", "v" => 0.9 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")
    assert_selector ".th-sched__step", count: 2

    start = all(".th-sched__step")[1].find("[aria-label='From']")
    assert_equal "07:15", start.value
    assert_equal "7:15 am", start.find("option[selected]").text
    assert_equal "07:15", all(".th-sched__step").first.find("[aria-label='To']").value
    assert_selector ".th-open__save--idle", visible: true

    all(".th-sched__step").first.find("[aria-label='Value']").set("0.75")
    click_on "Save and monitor it"

    assert_selector ".th-row__value", text: "2 segments"
    assert_equal [ { "t" => "00:00", "v" => 0.75 }, { "t" => "07:15", "v" => 0.9 } ],
                 Therapy::Sheet.current.setting("therapy/basal").data
  end

  test "the times read in the user's clock and are stored as 24-hour either way" do
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")
    assert_selector ".th-sched__step", count: 1
    assert_selector ".th-sched__step [aria-label='From'] option[value='19:30']", text: "7:30 pm"

    click_on "＋ Add a step"
    assert_selector ".th-sched__step", count: 2
    retime(all(".th-sched__step")[1].find("[aria-label='From']"), "19:30")
    all(".th-sched__step")[1].find("[aria-label='Value']").set("0.8")
    click_on "Save"
    assert_selector ".th-row__value", text: "2 segments"
    assert_equal "19:30", Therapy::Sheet.current.setting("therapy/basal").data.last["t"]

    @user.update!(clock: "24h")
    visit therapy_path(section: "therapy", open: "therapy/basal")
    assert_selector ".th-sched__step", count: 2
    assert_equal "19:30", all(".th-sched__step")[1].find("[aria-label='From'] option[selected]").text
    assert_equal "19:30", all(".th-sched__step")[1].find("[aria-label='From']").value
  end

  # It used to suggest halfway to midnight, which after 23:30 was 23:30 again —
  # a duplicate start the server refuses.
  test "adding a step after a last start of 23:30 suggests a free half hour" do
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 },
                                  { "t" => "23:30", "v" => 0.8 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")
    assert_selector ".th-sched__step", count: 2

    click_on "＋ Add a step"
    assert_selector ".th-sched__step", count: 3

    suggested = all(".th-sched__step").last.find("[aria-label='From']").value
    assert_equal "23:00", suggested
  end

  test "a step can be added and removed, but never the last one" do
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 },
                                  { "t" => "06:00", "v" => 0.85 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")
    assert_selector ".th-sched__step", count: 2

    click_on "＋ Add a step"
    assert_selector ".th-sched__step", count: 3

    all(".th-sched__step").last.find(".th-sched__drop").click
    all(".th-sched__step").last.find(".th-sched__drop").click
    assert_selector ".th-sched__step", count: 1

    # A day has to be covered, so the last one is not offered.
    assert_no_selector ".th-sched__drop", visible: true
  end

  test "a whole schedule can be written down from nothing" do
    visit therapy_path(section: "therapy", open: "therapy/cr")

    assert_selector ".th-sched__step", count: 0
    assert_selector ".th-open__save--idle", visible: true

    click_on "＋ Add a step"

    assert_selector ".th-sched__step", count: 1
    retime(find(".th-sched__step [aria-label='From']"), "00:00")
    find(".th-sched__step [aria-label='Value']").set("9")

    assert_selector "[data-therapy-editor-target='save']", visible: true
  end

  test "the reason and the buttons say less before tracking has started" do
    visit therapy_path(section: "algo", open: "algo/asmax")

    assert_selector ".th-open__save--idle", text: "Save"
    assert_no_selector ".th-open__why", visible: :all

    start_tracking
    visit therapy_path(section: "algo", open: "algo/asmax")

    assert_selector ".th-open__save--idle", text: "Save and monitor it"
    # Present but hidden: you cannot write a reason for a change you have not
    # made.
    assert_selector ".th-open__why", visible: :all
    assert_no_selector ".th-open__why", visible: true

    find(".th-step__nudge", text: "＋").click

    assert_selector ".th-open__why", visible: true
    assert_equal "Because…", find(".th-open__why")["placeholder"]
  end

  test "Cancel and Escape both put the sheet back" do
    visit therapy_path(section: "algo", open: "algo/asmax")
    click_on "Cancel"

    assert_no_selector ".th-sheet-open"
    assert_selector ".th-row__tap", text: "Autosens Max"

    visit therapy_path(section: "algo", open: "algo/asmax")
    find(".th-step__input").send_keys(:escape)

    assert_no_selector ".th-sheet-open"
    assert_selector ".th-section.is-open .th-section__name", text: "Algorithm"
  end

  # ---- and the change actually lands -----------------------------------

  test "saving writes the value down and closes the sheet" do
    start_tracking
    visit therapy_path(section: "algo", open: "algo/smbmin")

    find(".th-step__input").set("90")
    fill_in "Because…", with: "SMBs too timid after meals."
    click_on "Save and monitor it"

    assert_no_selector ".th-sheet-open"
    assert_selector ".th-row__value", text: "90 min"

    setting = Therapy::Sheet.current.setting("algo/smbmin")
    assert_equal 90, setting.data
    assert_equal "own", setting.state
    assert_equal Date.current, setting.changed_on

    entry = Therapy::Sheet.current.entries.sole
    assert_equal "change", entry.kind
    assert_equal "Max SMB Basal Minutes", entry.setting_name
    assert_equal 30, entry.old_data
    assert_equal 90, entry.new_data
    assert_equal "SMBs too timid after meals.", entry.reason
  end

  test "a schedule saves as segments, in order, and logs both whole lists" do
    start_tracking
    write_down("therapy/basal", [ { "t" => "00:00", "v" => 0.7 },
                                  { "t" => "06:00", "v" => 0.9 } ])

    visit therapy_path(section: "therapy", open: "therapy/basal")
    assert_selector ".th-sched__step", count: 2
    all(".th-sched__step")[1].find("[aria-label='Value']").set("0.85")
    click_on "Save and monitor it"

    assert_selector ".th-row__value", text: "2 segments"

    setting = Therapy::Sheet.current.setting("therapy/basal")
    assert_equal [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 } ],
                 setting.data

    entry = Therapy::Sheet.current.entries.sole
    assert_equal 0.9, entry.old_data.last["v"]
    assert_equal 0.85, entry.new_data.last["v"]
  end

  test "nothing is logged until tracking has started, and the value still lands" do
    visit therapy_path(section: "algo", open: "algo/asmax")

    find(".th-step__nudge", text: "＋").click
    click_on "Save"

    assert_selector ".th-row__value", text: "125%"
    assert_equal 1.25, Therapy::Sheet.current.setting("algo/asmax").data
    assert_equal 0, Therapy::Sheet.current.entries.count
  end

  # ---- the date and the same-day warning (SPEC §8.11.3) -----------------

  test "the date line reads as today until the answer is no" do
    start_tracking
    visit therapy_path(section: "algo", open: "algo/asmax")

    assert_no_selector ".th-date", visible: true
    find(".th-step__nudge", text: "＋").click

    assert_selector ".th-date", visible: true, text: "Saved as today's change."
    assert_no_selector ".th-cal", visible: true

    click_on "It was earlier"

    assert_selector ".th-cal", visible: true
    assert_selector ".mini-calendar button", minimum: 28
    # Never the browser's own date input.
    assert_no_selector "input[type=date]"
  end

  test "picking a day closes the calendar and says which day" do
    start_tracking
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path(section: "algo", open: "algo/asmax")

    find(".th-step__nudge", text: "＋").click
    click_on "It was earlier"
    find(".month-step[aria-label='Earlier month']").click

    assert_selector ".th-cal__month", text: "August 2026"
    find(".mini-calendar button[data-date='2026-08-14']").click

    assert_no_selector ".th-cal", visible: true
    assert_selector ".th-date", text: "Saved as 14 August 2026."
    assert_no_selector ".th-date", text: "Saved as today's change."
  ensure
    travel_back
  end

  # Stepping months must not take the half-typed change with it, which is the
  # whole reason the calendar is a frame of its own.
  test "the calendar keeps the value and the reason typed beside it" do
    start_tracking
    visit therapy_path(section: "algo", open: "algo/smbmin")

    find(".th-step__input").set("90")
    fill_in "Because…", with: "SMBs too timid after meals."
    click_on "It was earlier"
    find(".month-step[aria-label='Earlier month']").click
    assert_selector ".mini-calendar button", minimum: 28

    assert_equal "90", find(".th-step__input").value
    assert_equal "SMBs too timid after meals.", find(".th-open__why").value
  end

  test "it was today after all puts the line back" do
    start_tracking
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path(section: "algo", open: "algo/asmax")

    find(".th-step__nudge", text: "＋").click
    click_on "It was earlier"
    find(".mini-calendar button[data-date='2026-09-01']").click
    assert_selector ".th-date", text: "Saved as 1 September 2026."

    click_on "Pick another day"
    click_on "It was today after all"

    assert_selector ".th-date", text: "Saved as today's change."
    assert_no_selector ".th-cal", visible: true
  ensure
    travel_back
  end

  test "a backdated change is filed on the day that was chosen" do
    start_tracking
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path(section: "algo", open: "algo/smbmin")

    find(".th-step__input").set("90")
    click_on "It was earlier"
    find(".month-step[aria-label='Earlier month']").click
    find(".mini-calendar button[data-date='2026-08-14']").click
    click_on "Save and monitor it"

    assert_selector ".th-row__value", text: "90 min"
    entry = Therapy::Sheet.current.entries.sole
    assert_equal Date.new(2026, 8, 14), entry.changed_on
    assert_equal Date.new(2026, 8, 14), Therapy::Sheet.current.setting("algo/smbmin").changed_on
  ensure
    travel_back
  end

  # We recommend; the user decides. The notice never blocks.
  test "a second change the same day is warned about and still saves" do
    start_tracking
    visit therapy_path(section: "algo", open: "algo/smbmin")
    find(".th-step__input").set("90")
    # Logged and nothing more, so the warning below is about the day carrying a
    # change rather than about the day carrying an experiment.
    click_on "Save without monitoring"
    assert_selector ".th-row__value", text: "90 min"

    find(".th-row__tap", text: "Autosens Max").click
    assert_no_selector ".th-warn", visible: true

    find(".th-step__nudge", text: "＋").click

    assert_selector ".th-warn",
                    text: "You changed Max SMB Basal Minutes today. " \
                          "See what that does before changing more."
    assert_selector ".th-open__save--warn", text: "Save and monitor it anyway"
    assert_no_selector "[data-therapy-editor-target='save']", visible: true
    # D25: both buttons stay, so the row never changes shape under the reader.
    assert_selector ".th-open__plain", text: "Save without monitoring"

    click_on "Save and monitor it anyway"

    assert_selector ".th-row__value", text: "125%"
    assert_equal 2, Therapy::Sheet.current.entries.count
  end

  test "two changes on a day make the warning count them" do
    start_tracking
    sheet = Therapy::Sheet.current
    [ [ "therapy/iob", "Max IOB" ], [ "algo/uam", "Enable UAM" ] ].each do |key, name|
      sheet.entries.create!(kind: "change", setting_key: key, setting_name: name,
                            changed_on: Date.current, old_value: JSON.dump(1),
                            new_value: JSON.dump(2))
    end

    visit therapy_path(section: "algo", open: "algo/asmax")
    find(".th-step__nudge", text: "＋").click

    assert_selector ".th-warn",
                    text: "You changed 2 settings today. " \
                          "See what that does before changing more."
  end

  # The warning follows the day being saved, not the day it is being typed on.
  test "backdating away from a busy day takes the warning with it" do
    start_tracking
    travel_to Time.utc(2026, 9, 3, 12)
    Therapy::Sheet.current.entries.create!(
      kind: "change", setting_key: "therapy/iob", setting_name: "Max IOB",
      changed_on: Date.new(2026, 9, 3), old_value: JSON.dump(0), new_value: JSON.dump(3)
    )

    visit therapy_path(section: "algo", open: "algo/asmax")
    find(".th-step__nudge", text: "＋").click
    assert_selector ".th-warn", visible: true

    click_on "It was earlier"
    find(".month-step[aria-label='Earlier month']").click
    find(".mini-calendar button[data-date='2026-08-14']").click

    assert_no_selector ".th-warn", visible: true
    assert_selector "[data-therapy-editor-target='save']", visible: true
  ensure
    travel_back
  end

  test "the calendar never offers a day that has not happened" do
    start_tracking
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path(section: "algo", open: "algo/asmax")

    find(".th-step__nudge", text: "＋").click
    click_on "It was earlier"

    assert_selector ".mini-calendar button[data-date='2026-09-03']"
    assert_no_selector ".mini-calendar button[data-date='2026-09-04']"
    assert_selector ".mini-calendar button[disabled]", count: 27
    # And there is no later month to step to.
    assert_selector ".month-step--spent"
  ensure
    travel_back
  end

  # ---- the timeline (SPEC §8.11.4) --------------------------------------

  def seed_a_log
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Date.new(2025, 12, 14))
    [ [ "algo/asmax", "Autosens Max", Date.new(2026, 7, 20), 1.2, 1.3 ],
      [ "algo/smbmin", "Max SMB Basal Minutes", Date.new(2026, 7, 20), 30, 90 ],
      [ "algo/dia", "Duration of Insulin Action", Date.new(2026, 3, 12), 6, 7 ] ]
      .each do |key, name, on, old, new|
      sheet.entries.create!(kind: "change", setting_key: key, setting_name: name,
                            changed_on: on, old_value: JSON.dump(old),
                            new_value: JSON.dump(new))
    end
    sheet.entries.create!(kind: "origin", changed_on: Date.new(2025, 12, 14))
  end

  # Hover drops every other entry and every other dot to .42: the rest of the
  # sheet steps back so you can read one change. Opacity only, and CSS only.
  test "hovering one entry steps the rest of the timeline back" do
    seed_a_log
    visit therapy_path

    assert_selector ".th-entry", count: 4
    before = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".th-entry")].map((e) => getComputedStyle(e).opacity)
    JS
    assert_equal [ "1", "1", "1", "1" ], before

    find(".th-entry", text: "Autosens Max").hover

    measured = page.evaluate_script(<<~JS)
      (() => {
        const entries = [...document.querySelectorAll(".th-entry")]
        const named = (text) => entries.find((e) => e.textContent.includes(text))
        const days = [...document.querySelectorAll(".th-day")]
        return {
          hovered: getComputedStyle(named("Autosens Max")).opacity,
          other: getComputedStyle(named("Duration of Insulin Action")).opacity,
          sameDay: getComputedStyle(named("Max SMB Basal Minutes")).opacity,
          liveDot: getComputedStyle(days[0].querySelector(".th-dot")).opacity,
          dimDot: getComputedStyle(days[1].querySelector(".th-dot")).opacity,
          dimDate: getComputedStyle(days[1].querySelector(".th-day__date")).opacity
        }
      })()
    JS

    assert_equal "1", measured["hovered"]
    assert_equal "0.42", measured["other"]
    # Its neighbour under the same dot steps back too: one change at a time.
    assert_equal "0.42", measured["sameDay"]
    # The day the pointer is in keeps its dot and its date.
    assert_equal "1", measured["liveDot"]
    assert_equal "0.42", measured["dimDot"]
    assert_equal "0.42", measured["dimDate"]
  end

  test "the spine runs from the first dot to the last and no further" do
    seed_a_log
    visit therapy_path

    measured = page.evaluate_script(<<~JS)
      (() => {
        const days = [...document.querySelectorAll(".th-day")]
        const spine = (d) => {
          const style = getComputedStyle(d, "::before")
          return style.content === "none" ? null : style.backgroundColor
        }
        const dot = (d) => d.querySelector(".th-dot").getBoundingClientRect()
        return { spines: days.map(spine),
                 dotLefts: days.map((d) => Math.round(dot(d).left)),
                 dotSize: Math.round(dot(days[0]).width) }
      })()
    JS

    # Three days for four entries — two of them share 20 July — and every day
    # but the last draws its own length of the spine.
    assert_equal 3, measured["spines"].length
    assert_equal 2, measured["spines"].compact.length
    assert_nil measured["spines"].last
    # One column, so the dots line up into a spine.
    assert_equal 1, measured["dotLefts"].uniq.length
    assert_equal 9, measured["dotSize"]
  end

  test "a change made in the browser appears in the timeline under today" do
    start_tracking
    visit therapy_path(section: "algo", open: "algo/smbmin")

    find(".th-step__input").set("90")
    fill_in "Because…", with: "SMBs too timid after meals."
    click_on "Save and monitor it"

    within(".th-log") do
      assert_selector ".th-entry__name", text: "Max SMB Basal Minutes"
      assert_selector ".th-entry__delta", text: "30 → 90 min"
      assert_selector ".th-entry__why", text: "SMBs too timid after meals."
    end
    assert_selector ".th-day__date", text: I18n.l(Date.current, format: "%-d %b")
  end

  # ---- editing the timeline in place (SPEC §8.11.4) ---------------------

  test "tapping a reason edits it in place, and Enter saves it" do
    seed_a_log
    visit therapy_path

    entry = find(".th-entry", text: "Autosens Max")
    entry.find(".th-entry__ask", text: "Add a reason").click

    field = entry.find(".th-entry__edit input")
    field.set("Letting it lean harder on the same afternoons.")
    field.send_keys(:enter)

    assert_selector ".th-entry__why", text: "Letting it lean harder on the same afternoons."
    assert_no_selector ".th-entry__ask", text: "Add a reason", count: 4
  end

  test "Escape puts a reason back the way it was" do
    seed_a_log
    Therapy::Sheet.current.entries.find_by!(setting_key: "algo/asmax")
                  .update!(reason: "The original words.")
    visit therapy_path

    entry = find(".th-entry", text: "Autosens Max")
    entry.find(".th-entry__why").click
    field = entry.find(".th-entry__edit input")
    field.set("Something else entirely")
    field.send_keys(:escape)

    assert_selector ".th-entry__why", text: "The original words."
    assert_equal "The original words.",
                 Therapy::Sheet.current.entries.find_by!(setting_key: "algo/asmax").reason
  end

  # A date belongs to the whole day: several changes share one dot and one
  # date, and moving it moves all of them.
  test "tapping a date opens the calendar and picking a day moves that whole day" do
    seed_a_log
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path

    assert_no_selector ".th-cal--entry"
    find("a.th-day__date", text: "20 Jul").click

    assert_selector ".th-cal--entry"
    assert_selector ".th-cal__month", text: "July 2026"
    settle_motion

    find(".mini-calendar", match: :first).find("button", text: "13", exact_text: true).click

    assert_no_selector ".th-cal--entry"
    assert_selector "a.th-day__date", text: "13 Jul"
    assert_no_selector "a.th-day__date", text: "20 Jul"
    # Both entries that shared 20 July moved together.
    moved = Therapy::Sheet.current.entries.on_day(Date.new(2026, 7, 13))
    assert_equal 2, moved.count
  ensure
    travel_back
  end

  test "leaving it where it was closes the calendar and changes nothing" do
    seed_a_log
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path

    find("a.th-day__date", text: "20 Jul").click
    assert_selector ".th-cal--entry"

    click_on "Leave it where it was"

    assert_no_selector ".th-cal--entry"
    assert_selector "a.th-day__date", text: "20 Jul"
  ensure
    travel_back
  end

  # Removal follows the sharing-settings pattern: affordance on hover, an
  # inline confirm, no dialog and no toast.
  test "removing an entry asks first, and leaves the setting alone" do
    start_tracking
    visit therapy_path(section: "algo", open: "algo/smbmin")
    find(".th-step__input").set("90")
    click_on "Save and monitor it"
    assert_selector ".th-row__value", text: "90 min"

    # The affordance appears on hover and nowhere else.
    assert_equal "0", page.evaluate_script(
      "getComputedStyle(document.querySelector('.th-entry__drop')).opacity"
    )
    # The sheet is still moving for a moment after a save (it grows and the
    # page scrolls), and a hover that lands on the old spot does not follow the
    # entry, so let it stop before pointing at it.
    settle_motion
    find(".th-entry", text: "Max SMB Basal Minutes").hover
    assert_equal "1", page.evaluate_script(
      "getComputedStyle(document.querySelector('.th-entry__drop')).opacity"
    )

    # The Remove pill is taller than the ✕ it replaces; the entry must not grow
    # with it, or everything under it jumps at the press.
    height = "document.querySelector('.th-entry').getBoundingClientRect().height"
    before = page.evaluate_script(height)
    find(".th-entry__drop").click

    assert_selector ".th-entry__confirm", text: "Remove"
    assert_in_delta before, page.evaluate_script(height), 1,
                    "the entry changed height when it asked"
    click_on "Remove"

    assert_no_selector ".th-log"
    # The history of the change is gone; the change is not.
    assert_selector ".th-row__value", text: "90 min"
    assert_equal 90, Therapy::Sheet.current.setting("algo/smbmin").data
  end

  test "cancelling the confirm leaves the entry where it was" do
    seed_a_log
    visit therapy_path

    find(".th-entry", text: "Autosens Max").hover
    find(".th-entry", text: "Autosens Max").find(".th-entry__drop").click
    assert_selector ".th-entry__confirm"

    click_on "Cancel"

    assert_no_selector ".th-entry__confirm"
    assert_selector ".th-entry__name", text: "Autosens Max"
    assert_equal 4, Therapy::Sheet.current.entries.count
  end

  # Only one at a time, and opening any of them closes the change sheet.
  test "opening a timeline editor closes the change sheet" do
    seed_a_log
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"

    find(".th-entry", text: "Duration of Insulin Action").hover
    find(".th-entry", text: "Duration of Insulin Action").find(".th-entry__drop").click

    assert_no_selector ".th-sheet-open"
    assert_selector ".th-entry__confirm"
    assert_selector ".th-row__tap", text: "Autosens Max"
  end

  test "opening a second timeline editor closes the first" do
    seed_a_log
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path

    find(".th-entry", text: "Autosens Max").hover
    find(".th-entry", text: "Autosens Max").find(".th-entry__drop").click
    assert_selector ".th-entry__confirm"

    find("a.th-day__date", text: "12 Mar").click

    assert_selector ".th-cal--entry"
    assert_no_selector ".th-entry__confirm"
  ensure
    travel_back
  end

  # ---- presets (SPEC §8.11.5) -------------------------------------------

  # Each step navigates, so each one is waited for: `click_on` takes what is on
  # the page at that instant, and on a stale one "Adjustments" matches the
  # section header rather than the chip.
  def add_a_preset(kind, name)
    click_on "＋ Add new"
    assert_selector ".th-add__row .chip", minimum: 1
    click_on kind
    assert_selector ".th-add__name"
    fill_in find(".th-add__name")["placeholder"], with: name
    click_on "Add it"
    # The caption is uppercased in CSS, so that is what the browser reads out.
    assert_selector ".th-group__caption", text: /#{Regexp.escape(name)}/i
  end

  test "a preset is added by naming it, and arrives with its own rows" do
    visit therapy_path(section: "adjust")

    assert_selector ".th-section__count", text: "None yet"
    add_a_preset("Override", "Sleep")

    assert_selector ".th-group__caption", text: /\AOVERRIDE · SLEEP\z/
    assert_selector ".th-row__name", text: "Basal Rate Adjustment"
    assert_selector ".th-row__name", text: "Override Max SMB Minutes"
    assert_selector ".th-row", count: 6
    assert_no_selector ".th-section__count", text: "None yet"
  end

  # Once tracking has begun, a new override is set up first: plain saves, nothing
  # on the timeline, and one line when the user says it is done (SPEC §8.11.5).
  test "a new override is set up with plain saves and goes on the timeline when it is created" do
    Therapy::Sheet.current.update!(started_on: Current.today - 30)
    visit therapy_path(section: "adjust")

    add_a_preset("Override", "Sleep")
    # Open, the caption row says only that it is being set up; the summary of
    # its values comes back when it is shut.
    assert_selector ".th-group__note", exact_text: "Setting up"
    assert_selector ".th-setup", exact_text: "Create Override"

    find(".th-row__tap", text: "Basal Rate Adjustment").click
    assert_selector ".th-open__save--idle", text: "Save"
    assert_no_selector ".th-open__plain"
    find(".th-step__nudge", text: "＋").click
    click_on "Save"
    assert_selector ".th-row__value", text: "105%"
    assert_equal 0, Therapy::Sheet.current.entries.count

    # One at a time: another is not offered until this one is created.
    assert_no_selector ".th-add__open"
    click_on "Create Override"
    assert_no_selector ".th-setup"
    assert_selector ".th-add__open", text: "Add new"
    assert_selector ".th-entry__group", text: /override · sleep/i
    assert_selector ".th-entry__name", text: "Added"
    assert_equal [ "preset_added" ], Therapy::Sheet.current.entries.pluck(:kind)

    # Shut, the caption row has its summary back.
    find(".th-group__fold").click
    assert_selector ".th-group__note", text: "105%"
    assert_no_selector ".th-group__note", text: /Setting up/
  end

  test "a temporary target is named for what it is for" do
    visit therapy_path(section: "adjust")

    click_on "＋ Add new"
    assert_selector ".th-add__row .chip", minimum: 1
    click_on "Temp Target"

    # Named for what it is for, and the hint says so in the app's own words.
    assert_selector ".th-add__name[placeholder='Name it, like Walk']"
    fill_in "Name it, like Walk", with: "Walk"
    click_on "Add it"

    assert_selector ".th-group__caption", text: /\ATEMP TARGET · WALK\z/
    assert_selector ".th-row", count: 2
    assert_selector ".th-row__value", text: "8.0 mmol/L"
    assert_selector ".th-row__value", text: "1 h"
  end

  test "cancelling the add flow leaves nothing behind" do
    visit therapy_path(section: "adjust")

    click_on "＋ Add new"
    assert_selector ".th-add__row .chip", minimum: 1
    click_on "Override"
    assert_selector ".th-add__name"

    click_on "Cancel"

    assert_selector ".th-add__open", text: "＋ Add new"
    assert_no_selector ".th-group__caption"
    assert_equal 0, Therapy::Sheet.current.presets.count
  end

  # AndroidAPS has no presets at all: Default Temp-Targets are three fixed slots
  # of its Overview screen, so there is nothing to add, and Simple Mode, which
  # ships on, takes the whole screen off the phone and so off the sheet.
  test "AndroidAPS has three fixed temp targets and nothing to add" do
    @user.update!(aid_app: "androidaps")
    visit therapy_path(section: "adjust")
    assert_no_selector ".th-section__name", text: "Default Temp-Targets"

    Therapy::Sheet.current.setting("general/simple").update!(data: false, state: "own")
    visit therapy_path(section: "adjust")

    assert_selector ".th-row__name", count: 6
    assert_selector ".th-row__name", text: "Eating Soon duration"
    assert_selector ".th-row__name", text: "Hypo target value"
    assert_no_selector ".th-add__open"
  end

  test "Loop calls them presets" do
    @user.update!(aid_app: "loop")
    visit therapy_path(section: "adjust")

    add_a_preset("Preset", "Cruise")

    assert_selector ".th-group__caption", text: /\APRESET · CRUISE\z/
    assert_selector ".th-row__name", text: "Overall Insulin Needs"
    assert_selector ".th-row__name", text: "Target Range"
  end

  # The caption row holds a fixed height and the confirm's buttons are smaller
  # than it, so nothing below moves when the question appears.
  test "removing a preset asks first, and the rows below do not move" do
    visit therapy_path(section: "adjust")
    add_a_preset("Override", "Sleep")
    assert_selector ".th-row", count: 6

    # Measured from the group's own top, not the viewport's: clicking scrolls
    # the ✕ into view, and a viewport-relative reading then calls a few pixels
    # of scroll a layout shift.
    where_the_rows_start = <<~JS
      (() => {
        const rows = document.querySelector(".th-rows");
        return rows.getBoundingClientRect().top -
               rows.parentElement.getBoundingClientRect().top;
      })()
    JS

    before = page.evaluate_script(where_the_rows_start)

    find(".th-group__drop").click

    assert_selector ".th-group__confirm", text: "Remove"
    after = page.evaluate_script(where_the_rows_start)
    assert_in_delta before, after, 1, "the rows below the caption should not move"

    click_on "Remove"

    assert_no_selector ".th-group__caption"
    assert_selector ".th-section__count", text: "None yet"
    assert_equal 0, Therapy::Sheet.current.presets.count
  end

  test "cancelling the remove leaves the preset where it was" do
    visit therapy_path(section: "adjust")
    add_a_preset("Override", "Sleep")

    find(".th-group__drop").click
    assert_selector ".th-group__confirm"
    within(".th-group__confirm") { click_on "Cancel" }

    assert_selector ".th-group__caption", text: /\AOVERRIDE · SLEEP\z/
    assert_equal 1, Therapy::Sheet.current.presets.count
  end

  # A preset's rows are ordinary settings, so they edit through the same sheet —
  # once it is built. While it is being set up they save plainly (SPEC §8.11.5).
  test "a finished preset's row edits through the change sheet like any other" do
    start_tracking
    visit therapy_path(section: "adjust")
    add_a_preset("Override", "Sleep")
    click_on "Create Override"
    assert_no_selector ".th-setup"

    find(".th-row__tap", text: "Basal Rate Adjustment").click

    assert_selector ".th-open__name", text: "Basal Rate Adjustment"
    assert_selector ".th-open__was", text: "100%"
    find(".th-step__input").set("80")
    click_on "Save and monitor it"

    assert_selector ".th-row__value", text: "80%"
    within(".th-log") do
      # Which override, above the line, in the sheet's own small caps.
      assert_selector ".th-entry__group", text: /override · sleep/i, minimum: 2
      assert_selector ".th-entry__name", text: "Basal Rate Adjustment"
      assert_selector ".th-entry__delta", text: "100 → 80%"
    end
  end

  # Two changes to one override on one day are one line on the timeline, and a
  # reason typed inside it does not close it on the person typing (SPEC §8.11.4).
  test "changes to one override fold into a group that opens and shuts" do
    start_tracking
    visit therapy_path(section: "adjust")
    add_a_preset("Override", "Sleep")
    click_on "Create Override"
    preset = Therapy::Sheet.current.presets.sole
    Therapy::Change.record!(sheet: Therapy::Sheet.current, key: preset.setting_key("pct"), value: "80",
                            units: Current.user.units)
    Therapy::Change.record!(sheet: Therapy::Sheet.current, key: preset.setting_key("smbadv"), value: "1",
                            units: Current.user.units)
    visit therapy_path

    within(".th-log") do
      assert_selector ".th-cluster__head", text: /2 changes/
      assert_selector ".th-cluster__names", text: "Override Max SMB Minutes, Basal Rate Adjustment"
      assert_no_selector ".th-cluster__rows"

      find(".th-cluster__head").click
      assert_selector ".th-cluster__rows .th-entry", count: 2
      assert_no_selector ".th-cluster__rows .th-entry__group"

      # A reason typed in a line keeps the group open.
      first(".th-cluster__rows .th-entry__ask").click
      find(".th-entry__edit input").set("Night lows").send_keys(:enter)
      assert_selector ".th-cluster__rows .th-entry__why", text: "Night lows"
      assert_selector ".th-cluster.is-open"

      find(".th-cluster__head").click
      assert_no_selector ".th-cluster__rows"
      assert_selector ".th-cluster__head", text: /2 changes/
    end
  end

  # ---- the first run (SPEC §8.11.6) -------------------------------------

  # An empty Therapy page is not an empty page: the loop app ships a value for
  # most of its settings, and only the ones it does not are genuinely unknown.
  test "a fresh sheet counts down the rows only the user can know" do
    visit therapy_path

    assert_selector ".th-start__intro",
                    text: "Your pump, your targets, your settings. " \
                          "Write them down so Diaberry can track them over time."
    assert_selector ".th-start__task",
                    text: "Just getting started? Fill in the blank 12 fields. " \
                          "Otherwise, copy your whole setup."
    assert_selector ".th-start__note", text: "Ready when nothing is blank."
    assert_selector ".th-start__go--idle"
    assert_no_selector ".th-log"

    # A blank row reads as absent; a shipped default reads as standing in.
    visit therapy_path(section: "therapy")
    assert_selector ".th-row__value--blank", text: "—", count: 9
    visit therapy_path(section: "algo")
    assert_selector ".th-row__value--default", text: "120%"
  end

  # Filling a blank row is not a change: there is nothing to change from.
  test "filling a blank row before the start says less and logs nothing" do
    visit therapy_path(section: "therapy", open: "therapy/iob")

    assert_selector ".th-open__was", text: "not written down"
    assert_no_selector ".th-open__why", visible: :all
    assert_no_selector ".th-date", visible: :all
    assert_selector ".th-open__save--idle", text: "Save"

    find(".th-step__input").set("3")
    click_on "Save"

    assert_selector ".th-row__value", text: "3 U"
    assert_selector ".th-start__task", text: "Fill in the blank 11 fields"
    assert_equal 0, Therapy::Sheet.current.entries.count
    assert_no_selector ".th-log"
  end

  test "keeping a section's defaults confirms them all in one tap" do
    visit therapy_path(section: "algo")

    assert_selector ".th-section__count", text: "31 to check"
    click_on "All 31 match"

    assert_no_selector ".th-keep"
    # The rows are the user's own now, so they read at full strength — the
    # nineteen on screen, and the twelve inside the closed fold too.
    assert_selector ".th-row__value--own", count: 19
    assert_no_selector ".th-row__value--default"
    assert_equal 36, Therapy::Sheet.current.settings
                       .where(key: Therapy::Tree.for("trio").section("algo").rows.map(&:key))
                       .own.count
    # And nothing in the log: everything settled before the start is what the
    # origin's one line will say (2026-09-10).
    assert_equal 0, Therapy::Sheet.current.entries.count
    assert_no_selector ".th-log"
  end

  # The gate is on all twelve, deliberately: the user is recording a starting
  # point, and a starting point with holes in it is not one.
  test "the button stays inert until the last row is written down, then starts" do
    sheet = Therapy::Sheet.current
    # Eleven of the twelve, leaving one for the browser to do.
    sheet.settings.where(key: sheet.tree.class_one_rows.map(&:key).drop(1))
         .update_all(state: "own")

    visit therapy_path
    assert_selector ".th-start__task", text: "Fill in the last blank field"
    assert_selector ".th-start__go--idle[disabled]"
    assert_no_selector ".th-start__form"

    visit therapy_path(section: "devices", open: "devices/pump")
    find(".chip", text: "Omnipod DASH").click
    click_on "Save"

    assert_selector ".th-start__note",
                    text: "Your setup is written down. From here, Diaberry tracks what you change."
    assert_no_selector ".th-start__task"
    assert_no_selector ".th-start__go--idle"

    click_on "Start tracking changes"

    assert_selector ".th-log"
    assert_selector ".th-entry__name", text: "You wrote your settings down"
    assert_selector ".th-entry__sub",
                    text: "Anything before this exists only if you remember it."
    assert_no_selector ".th-start"
    assert_selector ".th-intro", text: "Every change you make from here is tracked over time."
    assert_equal Date.current, Therapy::Sheet.current.started_on
  end

  # What the first run actually is, start to finish: one dot, whatever was
  # confirmed on the way there (2026-09-10).
  test "a section confirmed before the start is part of the origin's one line" do
    visit therapy_path(section: "algo")
    click_on "All 31 match"
    assert_no_selector ".th-keep"

    sheet = Therapy::Sheet.current
    sheet.settings.where(key: sheet.tree.class_one_rows.map(&:key)).update_all(state: "own")

    visit therapy_path
    click_on "Start tracking changes"

    within(".th-log") do
      assert_selector ".th-entry", count: 1
      assert_selector ".th-entry__name", text: "You wrote your settings down"
      assert_no_text "Algorithm"
    end
    assert_selector ".th-day", count: 1
  end

  # After the start, a default row is changed through the sheet like any other
  # and the one-tap confirmation is gone.
  test "once tracking has started a default row logs old to new" do
    sheet = Therapy::Sheet.current
    sheet.settings.where(key: sheet.tree.class_one_rows.map(&:key)).update_all(state: "own")
    visit therapy_path
    click_on "Start tracking changes"

    visit therapy_path(section: "algo")
    assert_no_selector ".th-keep"

    find(".th-row__tap", text: "Autosens Max").click
    assert_selector ".th-open__hint", text: "Trio's default, not yours yet"
    find(".th-step__nudge", text: "＋").click
    fill_in "Because…", with: "Letting it lean harder."
    click_on "Save and monitor it"

    within(".th-log") do
      assert_selector ".th-entry__name", text: "Autosens Max"
      assert_selector ".th-entry__delta", text: "120 → 125%"
      assert_selector ".th-entry__why", text: "Letting it lean harder."
    end
  end

  # ---- switching AID app (SPEC §8.11.8) ---------------------------------

  # The app chips live in Profile's Manage panel, which is the Default-mode
  # shape of it: the address and password an AID uploads to.
  def uploading_to_us
    UploadCredential.mint!(claimed: true) if UploadCredential.none?
    @user.update!(source_mode: "default")
  end

  # Waited for, not fired and forgotten: the click navigates, and reading the
  # new sheet out of the database before it lands finds nothing.
  def switch_to(app)
    visit profile_path(manage: 1)
    within(".source__apps") { click_on app }
    assert_text "Now set up for #{app}."
  end

  # Nothing is migrated between them. A basal rate off a Trio screen is not a
  # fact about Loop, and the two apps do not even agree on which settings
  # exist — so the old sheet is kept and the new one starts where every sheet
  # starts.
  test "switching app in Profile keeps the old sheet and hands over a fresh one" do
    uploading_to_us
    sheet = Therapy::Sheet.current
    sheet.settings.where(key: sheet.tree.class_one_rows.map(&:key)).update_all(state: "own")
    visit therapy_path
    click_on "Start tracking changes"
    assert_selector ".th-log"

    visit therapy_path(section: "algo", open: "algo/asmax")
    find(".th-step__nudge", text: "＋").click
    click_on "Save and monitor it"
    assert_selector ".th-entry__delta", text: "120 → 125%"

    switch_to "Loop"
    assert_text "Your old Therapy sheet is kept."

    # Profile is the one data screen with no tab strip (SPEC §7.2).
    visit therapy_path
    assert_selector ".page-title", text: "How my Loop is set up right now"
    assert_selector ".th-section", count: 4
    assert_selector ".th-start__task", text: "Fill in the blank 10 fields"
    # Loop's own row that Trio does not have, and no sign of Trio's.
    visit therapy_path(section: "therapy")
    assert_selector ".th-row__name", text: "Glucose Safety Limit"
    assert_no_selector ".th-row__name", text: "Max IOB"

    # And Trio's sheet is still whole underneath.
    trio = Therapy::Sheet.find_by!(aid_app: "trio")
    assert trio.started?
    assert_equal 1.25, trio.setting("algo/asmax").data
    assert_equal 2, trio.entries.count
  end

  test "switching back brings the old sheet and its timeline with it" do
    uploading_to_us
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Date.current - 60)
    sheet.setting("therapy/iob").update!(state: "own", data: 3)
    sheet.entries.create!(kind: "written_down", setting_key: "therapy/iob",
                          setting_name: "Max IOB", changed_on: Date.current - 20,
                          new_value: JSON.dump(3))

    switch_to "Loop"
    # Profile is the one data screen with no tab strip (SPEC §7.2).
    visit therapy_path
    assert_selector ".page-title", text: "How my Loop is set up right now"
    assert_no_selector ".th-log"

    switch_to "Trio"
    # Profile is the one data screen with no tab strip (SPEC §7.2).
    visit therapy_path

    assert_selector ".page-title", text: "How my Trio is set up right now"
    assert_selector ".th-entry__name", text: "Max IOB"
    assert_selector ".th-entry__delta", text: "written down as 3 U"
  end

  test "the switch is the first line of the new sheet's timeline once it starts" do
    uploading_to_us
    Therapy::Sheet.current.update!(started_on: Date.current - 60)

    switch_to "AndroidAPS"

    loop_sheet = Therapy::Sheet.find_by!(aid_app: "androidaps")
    loop_sheet.settings.where(key: loop_sheet.tree.class_one_rows.map(&:key))
              .update_all(state: "own")

    visit therapy_path
    click_on "Start tracking changes"

    within(".th-log") do
      assert_selector ".th-entry__name", text: "Switched from Trio to AndroidAPS"
      assert_selector ".th-entry__name", text: "You wrote your settings down"
    end
    assert_selector ".th-day", count: 1
  end

  # ---- door two: save and monitor it (SPEC §8.11.3, §8.4.3) ------------

  def started_sheet
    Diaberry::SyntheticTherapy.fill("trio", started: true, today: Current.today)
  end

  def dirty_the_sheet(value)
    field = find(".th-sheet-open input[type=number]", match: :first)
    field.set(value)
    field.native.send_keys(:tab)
  end

  test "both buttons are inert until the value really moves" do
    started_sheet
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"

    assert_selector ".th-open__save--idle[disabled]", text: "Save and monitor it"
    assert_selector ".th-open__plain--idle[disabled]", text: "Save without monitoring"
    assert_no_selector ".th-open__save:not(.th-open__save--idle)", visible: true

    dirty_the_sheet("140")

    assert_selector ".th-open__save:not([disabled])", text: "Save and monitor it"
    assert_selector ".th-open__plain:not([disabled])", text: "Save without monitoring"
    assert_no_selector ".th-open__save--idle", visible: true
  end

  test "save and monitor shows the status line, with the way back to Patterns" do
    started_sheet
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"

    dirty_the_sheet("140")
    fill_in "reason", with: "the nurse suggested it"
    find(".th-open__save", match: :first).click

    assert_selector ".experiment-line", text: /Experiment started\./
    assert_selector ".experiment-line__link", text: "See it in Patterns"

    run = Experiment.sole
    assert_equal "therapy", run.source
    assert_equal "the nurse suggested it", run.note
    assert_match(/\AAutosens Max → /, run.text)

    find(".experiment-line__link").click
    assert_selector ".experiment__badge", text: "EXPERIMENT RUNNING"
    assert_selector ".experiment__text", text: run.text
  end

  test "save without monitoring logs the change and says nothing" do
    started_sheet
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"

    dirty_the_sheet("140")
    find(".th-open__plain", match: :first).click

    assert_no_selector ".experiment-line"
    assert_selector ".th-entry", minimum: 1, wait: 5
    assert_equal 0, Experiment.count
  end

  test "a second change the same day offers to add to the first" do
    started_sheet
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"
    dirty_the_sheet("140")
    find(".th-open__save", match: :first).click
    assert_selector ".experiment-line"

    visit therapy_path(section: "algo", open: "algo/asmin")
    assert_selector ".th-sheet-open"
    dirty_the_sheet("80")

    assert_selector ".th-open__save", text: "Save and add to today's experiment"
    find(".th-open__save", match: :first).click

    assert_selector ".experiment-line"
    assert_equal 1, Experiment.count, "one experiment about the day, not two about a setting"
    assert_equal 2, Experiment.sole.therapy_change_ids.length
  end

  # ---- the sheet opens and shuts without moving the page (SPEC §8.11.2) ----

  # Every section, group and row lives in one turbo frame, so opening one moves
  # nothing: it used to be a whole-page visit, which put the reader back at the
  # tabs (user report: "it all jumps content up").
  test "opening a section leaves the page exactly where it was" do
    seed_a_log
    visit therapy_path
    page.execute_script("window.scrollTo(0, 240)")
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 0, "the page never scrolled, so it cannot say it stayed"

    find(".th-section__head", text: "Therapy").click
    assert_selector ".th-row__name", text: "Basal Rates"

    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 2
    assert_equal "/therapy", URI.parse(page.current_url).path
  end

  # Nor does saving one. The save used to be a whole-page redirect, and a
  # redirect is a visit, and a visit lands at the top of the page — so writing
  # down five settings in a row meant scrolling back down four times (user report:
  # "it just makes you dizzy"). It is a turbo stream now (SPEC §8.11.3).
  test "saving a setting leaves the page exactly where it was" do
    started_sheet
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"

    page.execute_script("window.scrollTo(0, 240)")
    before = page.evaluate_script("Math.round(window.scrollY)")
    assert_operator before, :>, 0, "the page never scrolled, so it cannot say it stayed"

    dirty_the_sheet("140")
    find(".th-open__plain", match: :first).click

    assert_no_selector ".th-sheet-open"
    assert_selector ".th-row__value", text: "140%"
    assert_selector ".th-section.is-open .th-row__name", text: "Autosens Max",
                    exact_text: true
    assert_in_delta before, page.evaluate_script("Math.round(window.scrollY)"), 2
  end

  # The other half of the same gesture. The sheet used to be cut away the
  # instant the swap landed, so everything under it jumped up by a whole
  # sheet's height (user report: "it just bam pushes it back"). The press starts the
  # close and the swap waits for it, the way a section is already shut — and it
  # shuts to the height of the row that replaces it, so there is one motion and
  # not two.
  test "the sheet retracts into its row before the swap lands, cancelled or saved" do
    started_sheet
    visit therapy_path(section: "algo", open: "algo/asmax")
    assert_selector ".th-sheet-open"
    settle_motion

    watch_height(".th-sheet-open")
    click_on "Cancel"
    assert_no_selector ".th-sheet-open"
    sleep 0.6
    grew_through_the_middle "the cancelled sheet vanished in one frame"

    find(".th-row__tap", text: "Autosens Max").click
    assert_selector ".th-sheet-open"
    settle_motion
    dirty_the_sheet("140")

    watch_height(".th-sheet-open")
    find(".th-open__plain", match: :first).click
    assert_no_selector ".th-sheet-open"
    sleep 0.6
    grew_through_the_middle "the saved sheet vanished in one frame"
    assert_selector ".th-row__value", text: "140%"
  end

  # And it grows into place rather than arriving at full height, which is the
  # rail tile's expansion and the thing that was asked for.
  test "a section's rows grow from nothing" do
    visit therapy_path
    watch_the_open_section

    find(".th-section__head", text: "Therapy").click
    assert_selector ".th-row__name", text: "Basal Rates"
    sleep 0.6

    grew_through_the_middle "the rows arrived at full height"
  end

  # The other half, and the harder one: by the time the sheet comes back the
  # rows are already gone, so the collapse starts at the press and the swap
  # waits for it.
  test "a section's rows collapse before the shut sheet lands" do
    visit therapy_path(section: "algo")
    assert_selector ".th-row__name", text: "Autosens Max"
    watch_the_open_section

    find(".th-section__head", text: "Algorithm").click
    assert_no_selector ".th-row__name", text: "Autosens Max"
    sleep 0.6

    grew_through_the_middle "the rows vanished in one frame"
  end

  # The chevron turns over rather than jumping between the two states. It has
  # declared `transition: transform` all along and never once ran it: the frame
  # hands back a new caret already at its destination (user report: "like in TIR on
  # right rail ... it also turns properly not just jumps from position A to B").
  test "the chevron turns over, both ways" do
    visit therapy_path

    watch_angle(".th-section.is-open .th-caret")
    find(".th-section__head", text: "Therapy").click
    assert_selector ".th-row__name", text: "Basal Rates"
    sleep 0.6
    turned_through_the_middle "the caret jumped open"

    watch_angle(".th-section.is-open .th-caret")
    find(".th-section__head", text: "Therapy").click
    assert_no_selector ".th-row__name", text: "Basal Rates"
    sleep 0.6
    turned_through_the_middle "the caret jumped shut"
  end

  # A fold clips; it does not shove. This is a real bug the suite caught: a flex
  # column given a height shrinks its children instead of clipping them, the
  # sheet absorbed all of it, and everything under the sheet slid for the length
  # of the fold — so a press on the 13th of a month landed on the 6th.
  test "what the fold reveals does not move while it is revealed" do
    seed_a_log
    travel_to Time.utc(2026, 9, 3, 12)
    visit therapy_path

    page.execute_script(<<~JS)
      window.__tops = []
      const start = performance.now()
      const tick = () => {
        const day = [ ...document.querySelectorAll(".mini-calendar button") ]
          .find((b) => b.textContent.trim() === "13")
        if (day) window.__tops.push(Math.round(day.getBoundingClientRect().top))
        if (performance.now() - start < 900) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS

    find("a.th-day__date", text: "20 Jul").click
    assert_selector ".th-cal--entry"
    sleep 0.6

    tops = page.evaluate_script("window.__tops")
    # Ten frames, not twenty: the fold is 280ms and a loaded machine gives what
    # frames it has — eighteen, once — where the drift this catches was 226px
    # over the same stretch.
    assert_operator tops.length, :>, 10, "nothing was measured"
    assert_operator tops.max - tops.min, :<=, 2,
                    "the day drifted #{tops.max - tops.min}px under the pointer"
  ensure
    travel_back
  end

  # A zoom is a resize, and a resize moves the layout under a pointer that has
  # not moved: the row that was hovered is somewhere else now, the row under the
  # pointer now was not before, and both of their backgrounds start travelling
  # in the same frame — while the browser scales the old raster over the top of
  # a layout it has not finished redoing. Two rows lit at once, at two different
  # widths (user report: "when you zoom out card is stuck for like a few ms").
  #
  # Read in one round trip so there is no race with the tenth of a second: the
  # listener runs inside `dispatchEvent`, so the style is already off by the
  # time the same script asks for it.
  test "nothing transitions while the viewport is changing size" do
    visit therapy_path(section: "therapy")
    assert_selector ".th-row__tap"

    assert_equal "0.14s", row_transition, "the rows fade their hover at rest"

    assert_equal "0s", page.evaluate_script(<<~JS), "a resize left the transitions running"
      (() => {
        window.dispatchEvent(new Event("resize"))
        return getComputedStyle(document.querySelector(".th-row__tap")).transitionDuration
      })()
    JS

    # And they come back on their own, without a second resize to release them.
    assert_equal "0.14s", row_transition, "the page stayed frozen"
  end

  def row_transition
    deadline = Time.current + 2
    loop do
      seen = page.evaluate_script(<<~JS)
        getComputedStyle(document.querySelector(".th-row__tap")).transitionDuration
      JS
      return seen if seen == "0.14s" || Time.current > deadline
      sleep 0.05
    end
  end

  # Every frame's height of whichever section is open, or -1 while none is.
  def watch_the_open_section
    page.execute_script(<<~JS)
      window.__seen = []
      const start = performance.now()
      const tick = () => {
        const body = document.querySelector(".th-section.is-open .th-section__body")
        window.__seen.push(body ? Math.round(body.getBoundingClientRect().height) : -1)
        if (performance.now() - start < 1200) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    JS
  end
end
