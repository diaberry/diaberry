require "application_system_test_case"

# On a phone the tab strip is wider than the screen and scrolls sideways, and
# every page draws its own. The page a tap arrived on began at the left, with the
# tab just tapped cut off at the edge under the fade.
class TabStripTest < ApplicationSystemTestCase
  # The strip's right padding, and the width the fade over it needs to clear.
  FADE = 56

  setup do
    # Therapy is the fifth tab; without an AID app there are four and the strip
    # barely overflows.
    @user = create_user(timezone: "UTC", aid_app: "trio")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
    resize_to PHONE
  end

  test "the tab you arrive on is in view, clear of the fade" do
    visit diary_path
    click_on "Appointments"

    assert_selector ".tabs a[aria-current='page']", text: "Appointments"
    assert_current_tab_in_view
  end

  test "Reports, the last tab, arrives in view too" do
    visit diary_path
    click_on "Reports"

    assert_selector ".tabs a[aria-current='page']", text: "Reports"
    assert_current_tab_in_view
  end

  # Centring Therapy slid the strip 34 to 89px and left the last letter of Diary
  # at the edge, though Therapy was already whole. A tab that is in view as the
  # page draws it stays put. On a Mac the window stops at 500px, where nothing
  # centres to anything, so this only bites on CI's real 390.
  test "a tab that is already in view does not move the strip" do
    visit diary_path
    click_on "Therapy"

    assert_selector ".tabs a[aria-current='page']", text: "Therapy"
    assert_equal 0, strip_scroll
  end

  test "the first tabs stay where they were" do
    visit appointment_desk_path
    click_on "Diary"

    assert_selector ".tabs a[aria-current='page']", text: "Diary"
    assert_equal 0, strip_scroll
  end

  private

  def strip_scroll
    page.evaluate_script("document.querySelector('.tabs-scroll').scrollLeft")
  end

  # Stimulus connects the controller as the page lands, and the scroll is set
  # in the same breath, so there is nothing to wait for beyond the page itself.
  def assert_current_tab_in_view
    box = page.evaluate_script(<<~JS)
      (() => {
        const strip = document.querySelector(".tabs-scroll").getBoundingClientRect()
        const tab = document.querySelector(".tabs a[aria-current]").getBoundingClientRect()
        return { stripLeft: strip.left, stripRight: strip.right, left: tab.left, right: tab.right }
      })()
    JS

    assert_operator box["left"], :>=, box["stripLeft"] - 1, "the tab starts left of the strip: #{box}"
    assert_operator box["right"], :<=, box["stripRight"] - FADE + 1, "the tab runs under the fade: #{box}"
  end
end
