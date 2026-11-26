require "test_helper"

# "Add Diaberry to your phone" is for someone reading on a computer (SPEC §7.5).
# Two things say they are not: a window narrower than the phone layout, and a
# touch screen. The second is for the devices the server cannot name — an iPad
# sends a Mac's user agent and is wider than 860px, and a phone asking for the
# desktop site is the same — so no `devices` row ever calls them a phone.
#
# Asserted against the stylesheet rather than a browser, as the touch-hover test
# is: the browsers the suite drives report a mouse.
class Install::PromptCssTest < ActiveSupport::TestCase
  CSS = Rails.root.join("app/assets/stylesheets/app.css").read.gsub(%r{/\*.*?\*/}m, "")

  test "the prompt is hidden under 860px and on a coarse pointer" do
    assert_match(
      /@media \(max-width:\s*859px\),\s*\(pointer:\s*coarse\)\s*\{\s*\.install-prompt\s*\{\s*display:\s*none\s*\}\s*\}/,
      CSS
    )
  end
end
