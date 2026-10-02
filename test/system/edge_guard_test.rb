require "application_system_test_case"

# The strip over the top edge that keeps iOS 26's blur off the header
# (app.css, `.edge-guard`) is there at rest and goes as soon as the page moves.
# Kept until the header had left the screen, the header slid up under an opaque
# edge and was sliced by it. The strip is only drawn in an installed app; its
# `hidden` is what a browser can show.
class EdgeGuardTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
    resize_to PHONE
  end

  test "the strip is there at the top, gone once the page has moved, and back at the top" do
    visit profile_path
    assert_selector ".app-header"

    assert_equal false, strip_hidden

    scroll_to_y 1
    assert_equal false, strip_hidden, "a nudge of a pixel is still the top"

    scroll_to_y 40
    assert_operator header_bottom, :>, 0, "this is the point: the header is still on screen"
    assert_equal true, strip_hidden, "the strip sliced the header while it was still showing"

    scroll_to_y 600
    assert_equal true, strip_hidden

    scroll_to_y 0
    assert_equal false, strip_hidden
  end

  private

  # A scroll event is delivered a frame later, and the strip answers to it.
  def scroll_to_y(y)
    page.execute_script("window.scrollTo(0, #{y})")
    page.evaluate_async_script(<<~JS)
      const done = arguments[arguments.length - 1]
      requestAnimationFrame(() => requestAnimationFrame(() => done(true)))
    JS
  end

  def strip_hidden = page.evaluate_script("document.querySelector('.edge-guard').hidden")

  def header_bottom = page.evaluate_script("document.querySelector('.app-header').getBoundingClientRect().bottom")
end
