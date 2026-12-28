require "application_system_test_case"

class TaggingTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_days(20)
    already_on_a_phone
    sign_in_through_recovery
  end

  def seed_days(count)
    rows = []
    (0...count).each do |back|
      date = Current.today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      12.times { |i| rows << { measured_at: midnight + (i * 60).minutes, value_mgdl: 120,
                               source_uid: "s-#{date}-#{i}", day: date } }
    end
    GlucoseReading.import(rows)
    (0...count).each { DayStat.recompute(Current.today - it, user: @user) }
  end

  def cell_for(date) = find("#day-cell-#{date.iso8601}")

  # The + on a cell adds *another* tag, so it only exists on a day that already
  # carries one. A day's first tag comes from paint mode or
  # from the day itself.
  test "an untagged day offers no picker of its own" do
    visit diary_path
    date = Current.today - 2

    cell_for(date).hover

    assert_no_selector "#day-cell-#{date.iso8601} .day-cell__tag-button"
    assert_no_selector "#day-cell-#{date.iso8601} .popover", visible: :all
  end

  test "a click beside a day without a tag is no error" do
    visit diary_path
    assert_selector ".day-cell"
    execute_script("window.__errors = []; addEventListener('error', (e) => window.__errors.push(e.message))")

    execute_script("document.body.click()")

    assert_equal [], evaluate_script("window.__errors")
  end

  test "a second tag goes on a day from its own picker, and comes back off" do
    date = Current.today - 2
    DayTag.create!(tag: Tag.find_by!(name: "Travel"), day: date)
    visit diary_path

    cell = cell_for(date)
    cell.hover
    cell.find(".day-cell__tag-button").click

    assert_selector "#day-cell-#{date.iso8601} .popover", visible: true
    within("#day-cell-#{date.iso8601} .popover") { click_on "Sick" }

    assert_selector "#day-cell-#{date.iso8601} .tag-chip", text: "Sick"
    assert_equal 2, DayTag.count

    cell_for(date).hover
    cell_for(date).find(".day-cell__tag-button").click
    within("#day-cell-#{date.iso8601} .popover") { click_on "Sick" }

    assert_no_selector "#day-cell-#{date.iso8601} .tag-chip", text: "Sick"
    assert_selector "#day-cell-#{date.iso8601} .tag-chip", text: "Travel"
    assert_equal 1, DayTag.count
  end

  test "the ✕ on a chip takes that tag off" do
    date = Current.today - 3
    DayTag.create!(tag: Tag.find_by!(name: "Travel"), day: date)
    visit diary_path

    cell = cell_for(date)
    cell.hover
    cell.find(".tag-chip__remove").click

    assert_no_selector "#day-cell-#{date.iso8601} .tag-chip"
    assert_equal 0, DayTag.count
  end

  # A cell replaced by a Turbo Stream must not replay the grid's entrance
  # animation: it reads as the card blinking out and back in.
  test "tagging a day does not make its card flash" do
    date = Current.today - 2
    DayTag.create!(tag: Tag.find_by!(name: "Travel"), day: date)
    visit diary_path

    cell = cell_for(date)
    cell.hover
    cell.find(".day-cell__tag-button").click
    within("#day-cell-#{date.iso8601} .popover") { click_on "Sick" }
    assert_selector "#day-cell-#{date.iso8601} .tag-chip", text: "Sick"

    assert_selector "#day-cell-#{date.iso8601}.day-cell--quiet"
    assert_equal "none", page.evaluate_script(
      "getComputedStyle(document.querySelector('#day-cell-#{date.iso8601}')).animationName")
  end

  # Every cell answers the pointer, filler days included.
  test "a day outside the window still answers the pointer" do
    visit diary_path

    # Wait for the calendar before asking it anything: `first(minimum: 0)`
    # answers nil on a page that has not painted yet, and the guard below would
    # read that as "no filler cells" and skip a test that should have run.
    assert_selector "#day-cell-#{Current.today.iso8601}"

    # minimum: 0, or Capybara raises before the guard below can skip: this
    # window has no filler cells at all when it happens to start on a Monday,
    # which it did on 10 August 2026.
    skip "this window starts on a Monday" if first(".day-cell--filler", minimum: 0).nil?

    assert_equal "default", page.evaluate_script(
      "getComputedStyle(document.querySelector('.day-cell--filler')).cursor")
    assert_equal "om-rise", page.evaluate_script(
      "getComputedStyle(document.querySelector('.day-cell--filler')).animationName")
  end

  # The tray opens the way everything else on the app opens (SPEC §7.3): it
  # grows from nothing under the tab strip, and Done collapses it.
  test "the tag tray grows into place, and collapses on the way out" do
    visit diary_path

    watch_height(".paint-panel")
    find(".pen-button").click
    assert_selector ".paint-panel", visible: true
    sleep 0.6
    grew_through_the_middle "the tray appeared at full height"

    watch_height(".paint-panel")
    click_on "Done"
    assert_no_selector ".paint-panel", visible: true
    sleep 0.6
    grew_through_the_middle "the tray vanished in one frame"
  end

  # The M6 acceptance criterion: arm a tag, drag across days.
  test "paint mode drags one tag across a run of days" do
    visit diary_path

    find(".pen-button").click
    assert_selector ".paint-panel", visible: true
    assert_text "Pick one or more tags."

    find(".chip--armable", text: "Exercise").click
    assert_text "Click or drag across days. Click again to take off."

    days = [ Current.today - 4, Current.today - 3, Current.today - 2 ]
    first = cell_for(days.first)

    page.driver.browser.action
        .move_to(first.native).click_and_hold
        .move_to(cell_for(days.second).native)
        .move_to(cell_for(days.third).native)
        .release.perform

    days.each do |day|
      assert_selector "#day-cell-#{day.iso8601} .tag-chip", text: "Exercise"
    end
    assert_equal 3, DayTag.count
  end

  test "dragging only ever adds, so a slip cannot strip a fortnight" do
    days = [ Current.today - 4, Current.today - 3 ]
    days.each { DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: it) }
    visit diary_path

    find(".pen-button").click
    find(".chip--armable", text: "Sick").click

    page.driver.browser.action
        .move_to(cell_for(days.first).native).click_and_hold
        .move_to(cell_for(days.second).native)
        .release.perform

    # the first day toggled off, the one dragged over kept its tag
    assert_no_selector "#day-cell-#{days.first.iso8601} .tag-chip", text: "Sick"
    assert_selector "#day-cell-#{days.second.iso8601} .tag-chip", text: "Sick"
  end

  test "paint mode arms more than one tag at a time" do
    visit diary_path
    find(".pen-button").click
    find(".chip--armable", text: "Sick").click
    find(".chip--armable", text: "Travel").click

    date = Current.today - 5
    cell_for(date).click

    assert_selector "#day-cell-#{date.iso8601} .tag-chip", text: "Sick"
    assert_selector "#day-cell-#{date.iso8601} .tag-chip", text: "Travel"
  end

  test "clicking a day opens it again once paint mode is done" do
    visit diary_path
    find(".pen-button").click
    find(".chip--armable", text: "Sick").click
    click_on "Done"

    assert_no_selector ".paint-panel", visible: true

    cell_for(Current.today - 2).click

    assert_selector ".chart--glucose"
  end

  test "the phone detail card tags the day it is showing" do
    resize_to PHONE
    visit diary_path

    date = Current.today - 2
    find("#day-dot-#{date.iso8601}").click
    # Wait for the card to be showing that day: tagging before the visit lands
    # puts the tag on whichever day the card still held.
    assert_selector "#day-dot-#{date.iso8601}[aria-current=true]"

    within(".day-detail") { click_on "Hormones" }

    assert_selector ".day-detail .chip[aria-pressed=true]", text: "Hormones"
    assert_selector "#day-dot-#{date.iso8601}.day-dot--tagged"
  end

  # The grid plays its arrival once, when the Diary opens. Tagging replaces that
  # day's ring and the card under the grid inside a grid that is already on
  # screen, and what replaces them must not play the arrival again. A tap on a
  # ring first would hide this, since that visit takes the arrival away, so it
  # tags the day the card opened on.
  test "tagging a day on a phone does not redraw its ring" do
    resize_to PHONE
    visit diary_path
    today = Current.today

    assert_selector "#day-dot-#{today.iso8601}[aria-current=true]"
    assert_the_grid_is_at_rest

    within(".day-detail") { click_on "Hormones" }
    assert_selector "#day-dot-#{today.iso8601}.day-dot--tagged"

    assert_equal 0, animations_in_the_grid, "the ring or the card played its arrival again: #{what_is_animating.inspect}"
  end

  test "the daily view tags the day it is showing" do
    date = Current.today - 2
    visit day_path(date)

    find(".day__tag-button").click
    within(".day__tags .popover") { click_on "Stress" }

    assert_selector ".day__tags .tag-chip", text: "Stress"

    find(".day__tags .tag-chip__remove").click

    assert_no_selector ".day__tags .tag-chip"
  end

  test "a tag is added to the library and removed from it, twice-confirmed" do
    visit profile_path

    fill_in "tag[name]", with: "Night shift"
    click_on "Add"

    assert_selector ".tag-chip", text: "Night shift"

    chip = find(".tag-chip", text: "Night shift")
    chip.find(".tag-chip__remove").click

    assert_selector ".tag-chip", text: "Really delete?"
    find(".tag-chip.is-armed .tag-chip__remove").click

    assert_no_selector ".tag-chip", text: "Night shift"
  end
  # The picker has to open back into the page from wherever the pen is: at the
  # right edge of the card on a wide screen, and at the left of its own line on
  # a phone. Centred on the button, it ran off the side of a phone.
  test "the day's tag picker stays on screen on a phone" do
    resize_to PHONE
    date = Current.today - 2
    DayTag.create!(tag: Tag.find_by!(name: "Travel"), day: date)
    visit day_path(date)

    find(".day__tag-button").click

    box = page.evaluate_script(<<~JS)
      (() => {
        const p = document.querySelector('.day__tag-pen .popover').getBoundingClientRect()
        return { left: p.left, right: p.right, width: window.innerWidth }
      })()
    JS

    assert_operator box["left"], :>=, 0
    assert_operator box["right"], :<=, box["width"]
  end

  private

  # Keyframe animations only: the arrival is made of them. A chip fading to its
  # pressed colour is a transition, and is meant to be there.
  def animations_in_the_grid
    page.evaluate_script(<<~JS)
      document.querySelector(".calendar-phone").getAnimations({ subtree: true })
        .filter((a) => a instanceof CSSAnimation).length
    JS
  end

  def what_is_animating
    page.evaluate_script(<<~JS)
      document.querySelector(".calendar-phone").getAnimations({ subtree: true })
        .filter((a) => a instanceof CSSAnimation)
        .map((a) => [a.animationName, a.effect.target.className.toString().slice(0, 40)])
    JS
  end

  def assert_the_grid_is_at_rest
    page.document.synchronize(5) do
      raise Capybara::ExpectationNotMet, "the grid is still animating" unless animations_in_the_grid.zero?
    end
  end
end
