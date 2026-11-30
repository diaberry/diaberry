module Tour
  # The saved screens the tour plays on (SPEC §8.13): copies of what the real
  # screens draw over an example week, kept in `app/views/tour/screens/` and
  # handed over like files. The app never draws one; a test does, and fails when
  # a screen has changed since (`test/tour/`).
  #
  # There is one set of copies per way of showing a reading, because the example
  # shows the person's own units and clock and not a guess at them: four sets,
  # `mmol_12h` … `mgdl_24h`.
  module Screens
    # The screens a step can start on. Add one only when a step needs it, and
    # regenerate (`TOUR=write bin/rails test test/tour`).
    NAMES = %w[diary].freeze

    SETS = Glucose::Units::ALL.product(Clock::ALL).map { |units, clock| "#{units}_#{clock}" }.freeze

    # What the cursor needs to find on each screen, by name and by where it is.
    # The real views are never edited for the tour: the generator marks what
    # these selectors match with `data-tour="name"` as it saves the copy, and it
    # raises when one matches nothing, so a changed screen fails the staleness
    # test instead of silently leaving a step with nothing to point at.
    HOOKS = {
      "diary" => {
        "period" => ".period__label",
        "pen" => ".pen-button",
        "day" => ".day-cell:not(.day-cell--filler) .day-cell__open"
      }
    }.freeze

    class << self
      def set_for(user) = "#{user.units}_#{user.clock}"

      # The name a controller renders, relative to `app/views`.
      def template(name, user:) = "tour/screens/#{set_for(user)}/#{name}"

      def directory = Rails.root.join("app/views/tour/screens")

      def file(set, name) = directory.join(set, "#{name}.html.erb")
    end
  end
end
