require "test_helper"

# None of Diaberry's movement is information: the intro's crossfade, the
# progress ring, the setup screen's breathing days. A person who has asked their
# device for less of it gets none of it (SPEC §7.4).
#
# Asserted against the stylesheet rather than a browser, because emulating the
# preference over CDP leaks into every test that runs afterwards.
class ReducedMotionTest < ActiveSupport::TestCase
  CSS = Rails.root.join("app/assets/stylesheets/app.css").read

  test "one blanket rule turns off every animation and transition" do
    rule = CSS[/@media \(prefers-reduced-motion:\s*reduce\)\s*\{\s*\*\s*\{[^}]*\}/m]

    assert rule.present?, "the blanket rule is what makes this true for anything added later"
    assert_match(/animation:\s*none\s*!important/, rule)
    assert_match(/transition:\s*none\s*!important/, rule)
  end

  test "the setup screen's animations are declared after nothing that could outrank the rule" do
    # Every animation on that screen is a plain `animation:` or
    # `animation-name:` declaration, so `!important` in the media query wins.
    setup_rules = CSS.scan(/\.(?:setup|setup-tile|setup__[a-z]+|berry-mark--setup)\b[^{]*\{[^}]*\}/m)

    assert_operator setup_rules.length, :>, 20, "the grid, the words, the dots and the berry"
    setup_rules.each do |rule|
      assert_no_match(/animation[^;:]*:[^;]*!important/, rule,
                      "an !important animation would survive the preference")
    end
  end
end
