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
    #
    # `diary_month` is the Diary after "1 month" and Save in the period box: the
    # server works out what a month looks like, so a copy of it has to be drawn.
    NAMES = %w[diary diary_month].freeze

    SETS = Glucose::Units::ALL.product(Clock::ALL).map { |units, clock| "#{units}_#{clock}" }.freeze

    # What the cursor needs to find on each screen, by name and by where it is.
    # The real views are never edited for the tour: the generator marks what
    # these selectors match with `data-tour="name"` as it saves the copy, and it
    # raises when one matches nothing, so a changed screen fails the staleness
    # test instead of silently leaving a step with nothing to point at.
    #
    # A selector may use `:contains("text")`; the words it asks for are the app's
    # own (`Window::LENGTH_NAMES`), so that a screen that says something else
    # fails the same way a screen that lost an element does.
    DIARY = {
      "period" => ".period__label",
      "pen" => ".pen-button",
      "day" => ".day-cell:not(.day-cell--filler) .day-cell__open",
      # The period box. It is on the page all along, shut; the example opens it.
      "dialog" => ".dialog__panel",
      "month" => %(.dialog__body .chip:contains("#{Window::LENGTH_NAMES.fetch(30)}")),
      "save" => ".dialog__foot .pill--primary",
      "close" => ".dialog__close, .dialog__foot .pill:not(.pill--primary)",
      # The tray that tags several days at once.
      "paint-panel" => ".paint-panel",
      "sick" => %(.paint-panel .chip:contains("Sick")),
      "done" => ".paint-panel__foot .pill"
    }.freeze

    HOOKS = { "diary" => DIARY, "diary_month" => DIARY }.freeze

    # Markup a screen carries for the example to copy, not to show: one real
    # piece of the app's own page with the words that change left as
    # placeholders (SPEC §8.13). The example may clone one and fill it in; it may
    # not write markup of its own.
    #
    #   tag-block     what a day gains when it is tagged: its row of chips and the
    #                 small picker that goes with it
    #   period-month  the period box as the app draws it with "1 month" chosen
    TEMPLATES = {
      "diary" => %w[tag-block period-month],
      "diary_month" => %w[tag-block]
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
