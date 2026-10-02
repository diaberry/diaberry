require "application_system_test_case"

# `showModal()` focuses the first focusable thing inside a dialog, which is its
# close button, and a browser draws a focus ring on a control that was focused
# by script when nothing had focus before: every popup opened with a ring round
# its X, for a finger and a mouse alike. The panel takes the focus instead, so a
# screen reader still starts at the top of it and a keyboard's first Tab lands
# on the X, with the ring that Tab is owed.
class DialogFocusTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
  end

  test "the period dialog opens without a ring on its close button" do
    visit diary_path
    find(".period__label").click

    assert_selector "dialog[open] .dialog__head span", text: "Which period?"
    assert_focus_on_the_panel
  end

  test "the period dialog opens that way on a phone too" do
    resize_to PHONE
    visit diary_path
    find(".period__label").click

    assert_selector "dialog[open] .dialog__head span", text: "Which period?"
    assert_focus_on_the_panel
  end

  test "the day picker opens without a ring on its close button" do
    resize_to PHONE
    visit day_path(Current.today)
    find(".day-bar__chip").click

    assert_selector "dialog[open] .dialog__head", text: "Pick a day"
    assert_focus_on_the_panel
  end

  test "the panel keeps the focus when a choice inside it redraws the dialog" do
    visit diary_path
    find(".period__label").click
    assert_selector "dialog[open] .dialog__head span", text: "Which period?"

    click_on "1 month"
    assert_selector ".dialog__preview", text: "Last month"

    assert_equal 0, ringed_close_buttons
  end

  test "a dialog opened by a button has no ring on its close button" do
    visit profile_path
    click_on "Delete your account"

    assert_selector "dialog[open] .dialog__head span", text: "Delete everything?"
    assert_focus_on_the_panel
  end

  test "the first Tab from the panel reaches the close button, ringed for a keyboard" do
    visit diary_path
    find(".period__label").click
    assert_selector "dialog[open] .dialog__head span", text: "Which period?"

    page.driver.browser.action.send_keys(:tab).perform

    assert_equal "dialog__close", page.evaluate_script("document.activeElement.className")
    assert_equal 1, ringed_close_buttons, "a keyboard has to be able to see where it is"
  end

  private

  def assert_focus_on_the_panel
    assert page.evaluate_script("document.activeElement.classList.contains('dialog__panel')"),
           "focus is on #{page.evaluate_script("document.activeElement.outerHTML.slice(0, 80)")}"
    assert_equal 0, ringed_close_buttons
  end

  def ringed_close_buttons
    page.evaluate_script("document.querySelectorAll('dialog[open] .dialog__close:focus-visible').length")
  end
end
