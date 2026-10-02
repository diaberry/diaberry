require "test_helper"

# iOS keeps `:hover` on the last thing a finger touched, and after a page change
# re-applies it to whatever sits under that spot. A ‹ or › at the same place on
# every day therefore stayed lit for good. A mouse does the same in a narrowed
# window: the cursor stays where it clicked, and the pill that arrives under it
# looks chosen. A step control fills on hover only for a pointer that can hover
# on a screen wider than the phone layout, and answers a press with `:active`,
# which lets go.
#
# Asserted against the stylesheet rather than a browser: the browsers the suite
# drives report a mouse, so they could not show the difference.
class TouchHoverTest < ActiveSupport::TestCase
  CSS = Rails.root.join("app/assets/stylesheets/app.css").read.gsub(%r{/\*.*?\*/}m, "")
  HOVER_ONLY = /@media \(hover:\s*hover\) and \(min-width:\s*700px\)\s*\{(?:[^{}]*\{[^}]*\})*\s*\}/m
  RULE = /([^{}]*)\{([^{}]*)\}/

  # Every control that moves between days, months or periods, or answers a
  # question in the time zone window, and so sits at the same spot on the page
  # it leads to.
  STEPS = %w[
    .period__step .period__label .period__pill--back
    .month-step .day__back .day__step .zero-day__step
    .tz-chip-button .tz-kind .tz-calendar__day
  ].freeze

  test "no step control fills on :hover below 700px or without a pointer that can hover" do
    outside = CSS.gsub(HOVER_ONLY, "")

    lit = outside.scan(RULE).select do |selector, body|
      fill = body[/background:\s*([^;}]+)/, 1].to_s.strip
      next false if fill.empty? || fill == "none"

      selector.split(",").any? { |s| s.include?(":hover") && STEPS.any? { |step| s.include?(step) } }
    end

    assert_empty lit.map { |selector, _| selector.strip },
                 "these stay lit on a phone, or under a mouse in a narrow window, after a tap; " \
                 "put them in @media (hover:hover) and (min-width:700px) and give the press an :active rule"
  end

  test "each step control answers a press with :active" do
    rules = CSS.scan(RULE)

    STEPS.each do |step|
      pressed = rules.any? do |selector, body|
        selector.include?("#{step}:active") && body.match?(/background:\s*var\(--surface-hover\)/)
      end

      assert pressed, "#{step} has no :active fill, so a phone would show nothing under the finger"
    end
  end
end
