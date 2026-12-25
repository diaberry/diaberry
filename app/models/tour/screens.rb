module Tour
  # The saved screens the tour plays on (SPEC §8.13): copies of what the real
  # screens draw over example data, kept in `app/views/tour/screens/` and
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
    # `patterns_open` is Patterns with its first claim opened onto the days it
    # was worked out from, and `patterns_hide_stress` is Patterns with the stress
    # days left out: each is what the app answers to a press, and the server
    # decides what that is.
    #
    # The appointment desk is the same: `appointments_kept` is the desk after a
    # question has been asked, ticked off and kept with what the care team said.
    #
    # Therapy is the same: `therapy_devices` is the sheet with Devices opened,
    # `therapy_row` is it with one row's change sheet opened, and `therapy_saved`
    # is what the app answers when that change is saved with a reason.
    #
    # Reports is the same: `reports_open` is the builder with its list of parts
    # showing, `reports_diary` is that list with the Diary switched on, `report` is
    # what the app makes of it, and `reports_made` is the builder after, with the
    # new report first among the ones made.
    #
    # Profile is one screen, and what a press does there is in its templates:
    # the composer a person or a device is added in, the row that joins the list,
    # and the panel that hands over the link are each the app's own markup, kept
    # in the copy and filled in with the name that was written.
    NAMES = %w[diary diary_month day patterns patterns_open patterns_hide_stress
               therapy therapy_devices therapy_row therapy_saved
               appointments appointments_kept
               reports reports_open reports_diary report reports_made
               profile].freeze

    # What a copy of Profile leaves out, by the first words of each section: what
    # only a real install can say (the phone-install card, where the data comes
    # from, the passkeys, the devices signed in, the version) and what could not be
    # tried in an example (export, import, the danger zone), and the two links out of
    # the app, which an example has no business sending anyone through. The rest of
    # the page is the app's.
    PROFILE_LEFT_OUT = [ "Diaberry on your phone", "Where my data comes from", "My passkeys",
                         "Devices signed in", "Export my data", "Import from backup",
                         "Danger zone", "I need help", "About this app" ].freeze

    SETS = Glucose::Units::ALL.product(Clock::ALL).map { |units, clock| "#{units}_#{clock}" }.freeze

    # What the cursor needs to find on each screen, by name and by where it is.
    # The real views are never edited for the tour: the generator marks what
    # these selectors match with `data-tour="name"` as it saves the copy, and it
    # raises when one matches nothing, so a changed screen fails the staleness
    # test instead of silently leaving a step with nothing to point at.
    #
    # The one day the example opens: the Diary's tile for it is the only one that
    # opens (`day-open`), because a saved copy of a day is one day, and a tile that
    # opened another day's date would be telling a person something false.
    DAY_OPENED = Date.new(2026, 8, 17)

    # A selector may use `:contains("text")`; the words it asks for are the app's
    # own (`Window::LENGTH_NAMES`), so that a screen that says something else
    # fails the same way a screen that lost an element does.
    DIARY = {
      "period" => ".period__label",
      "pen" => ".pen-button",
      "day" => ".day-cell:not(.day-cell--filler) .day-cell__open",
      "day-open" => %(.day-cell[data-day="#{DAY_OPENED.iso8601}"] .day-cell__open),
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

    # A day, read: the glucose line and the loop's board are plots the pointer
    # reads, and the temporary targets are the pills under the line.
    DAY = {
      "chart-glucose" => ".chart-block[data-chart=glucose] svg.chart",
      "chart-adjustment" => ".adjust-lane__pill",
      "chart-board" => ".chart-block[data-chart=onboard] svg.chart",
      "back" => ".day__back"
    }.freeze

    # The first of the claims Patterns makes over the example data, the one the
    # example opens. A rule that stops being first fails the staleness test.
    PATTERN_OPENED = "time_of_day_highs"

    # Patterns: the card at the top, what the app has noticed, the experiments
    # (the button that opens the card, the card, a finished run's row), the four
    # parts of the day, and what the tags explain. A tag is named by the link
    # that hides its days, which is how the app itself says which tag a row is.
    PATTERNS = {
      "top" => ".tldr",
      "figure" => ".tldr-part__value",
      "panel" => ".patterns-panel",
      "try" => ".exp-slim .pill--primary",
      "exp-input" => %(.exp-form__input[name="experiment[text]"]),
      "exp-save" => ".exp-form__save",
      "exp-cancel" => ".exp-form__cancel",
      # Not under `#experiments`: the row the example adds is marked as well, and it
      # is kept outside the page's own in a template.
      "exp-row" => ".experiment__row",
      "part" => ".part-tile",
      "hide-stress" => %(.tag-row .link-button[href*="Stress"]),
      "hide-exercise" => %(.tag-row .link-button[href*="Exercise"])
    }.freeze

    PATTERNS_CLOSED = PATTERNS.merge(
      "pattern-open" => "#pattern-#{PATTERN_OPENED} .pattern__row"
    ).freeze

    PATTERNS_OPENED = PATTERNS.merge(
      "pattern-shut" => "#pattern-#{PATTERN_OPENED} .pattern__row"
    ).freeze

    # With the stress days hidden the same link says "Show these days", and a
    # chip at the top says so as well; both put them back.
    PATTERNS_HIDDEN = PATTERNS.except("hide-stress").merge(
      "show-stress" => %(.tag-row .link-button:contains("Show these days"), .chip--filter)
    ).freeze

    # The setting the example changes, the section it is in and its key in the
    # settings tree (`Therapy::Trees`). Every AID app's sheet has a row to show,
    # and the example uses Trio's: the account is Trio's and the tree is Trio's.
    THERAPY_SECTION = "devices"
    THERAPY_ROW = "devices/smooth"

    # Therapy: the sections, the one that opens, the row that opens a change
    # sheet, its switch, its reason and the save that only writes it down, and
    # the timeline, where the newest change is first.
    THERAPY = {
      "timeline" => ".th-log",
      "entry-first" => ".th-log .th-day:first-child .th-entry"
    }.freeze

    THERAPY_CLOSED = THERAPY.merge(
      "section-open" => %(.th-section__head:contains("Devices"))
    ).freeze

    THERAPY_DEVICES = THERAPY.merge(
      "section-shut" => ".th-section.is-open .th-section__head",
      "row-open" => %(.th-row__tap:contains("Smooth Glucose Value"))
    ).freeze

    THERAPY_ROW_OPEN = THERAPY.merge(
      "section-shut" => ".th-section.is-open .th-section__head",
      "switch" => ".th-sheet-open .th-toggle",
      "why" => ".th-sheet-open input.th-open__why",
      "record" => ".th-sheet-open button.th-open__plain:not(.th-open__plain--idle)",
      "cancel" => ".th-sheet-open .th-open__cancel"
    ).freeze

    # The appointment desk: the field a question is written in and the button that
    # adds it, the tick on a question once it is on the list, the box for what was
    # said, the buttons under it, and the visits before. Hooks on a question's row
    # are on the copies of the list the example swaps in (templates), not on the
    # page, which starts with no questions.
    APPOINTMENTS = {
      "ask-input" => ".questions__add .input--ask",
      "ask-add" => ".questions__add input[type=submit]",
      "ask-check" => ".ask-row__check",
      "said-input" => "#agreed_text",
      "test" => "#test-what-they-said",
      "keep" => "#keep-visit",
      "archive-row" => ".archive-row"
    }.freeze

    # What the kept visit says, in the "Last time" panel: what was asked and what
    # was said, which the example sets to what was written (see `tour_fakes`).
    APPOINTMENTS_KEPT = APPOINTMENTS.merge(
      "kept-question" => ".last-time__panel .ask-again__text",
      "kept-said" => ".last-time__panel .visit-note p"
    ).freeze

    # Reports: the lit preset, the link that opens the list of parts and the one
    # that closes it, the Diary's switch (named for what pressing it does, because
    # the app answers one with a different screen than the other), the button that
    # makes the report, and the reports already made. On the report itself: the two
    # buttons that print it, and the way back.
    REPORTS_MADE_LIST = { "made" => ".archive-row" }.freeze

    REPORTS_CLOSED = REPORTS_MADE_LIST.merge(
      "preset" => ".preset--on",
      "details-open" => %(.link-button:contains("Select what is included")),
      "make" => %(input[type=submit][value="Make report"])
    ).freeze

    REPORTS_OPENED = REPORTS_MADE_LIST.merge(
      "preset" => ".preset--on",
      "details-shut" => %(.link-button:contains("Hide what is included")),
      "diary-on" => %(a.toggle[aria-label="Include Diary"]),
      "make" => %(input[type=submit][value="Make report"])
    ).freeze

    REPORTS_WITH_DIARY = REPORTS_MADE_LIST.merge(
      "diary-off" => %(a.toggle[aria-label="Leave out Diary"]),
      "make" => %(input[type=submit][value="Make report"])
    ).freeze

    REPORT = {
      "pdf" => ".report__head .pill--primary",
      "print" => ".report__head .pill:not(.pill--primary)",
      "back" => ".report__head .day__back"
    }.freeze

    # Profile, at Who's looking out for me: the two ways to add, and what each opens.
    # The composer, the panel and the rows are on the copy as templates, so these
    # are found in them too.
    PROFILE = {
      "sharing" => "#sharing",
      "add-person" => %(.sharing__add a:contains("Add a person")),
      "add-device" => %(.sharing__add a:contains("Add a device")),
      "share-name" => "#share-name",
      "make-link" => %(.share-composer input[type=submit]),
      "share-cancel" => ".share-composer__head .link-button",
      "tile-tablet" => %(.icon-tile[title="Tablet"]),
      "dialog" => ".dialog--share .dialog__panel",
      "copy" => %([data-action="copy#copy"]),
      "share-close" => ".share-panel__close",
      "setup-open" => %(.share-panel__setup button:contains("Set it up from another device")),
      "qr-code" => ".share-qr"
    }.freeze

    HOOKS = {
      "diary" => DIARY, "diary_month" => DIARY, "day" => DAY,
      "patterns" => PATTERNS_CLOSED, "patterns_open" => PATTERNS_OPENED, "patterns_hide_stress" => PATTERNS_HIDDEN,
      "therapy" => THERAPY_CLOSED, "therapy_devices" => THERAPY_DEVICES, "therapy_row" => THERAPY_ROW_OPEN,
      "therapy_saved" => THERAPY,
      "appointments" => APPOINTMENTS, "appointments_kept" => APPOINTMENTS_KEPT,
      "reports" => REPORTS_CLOSED, "reports_open" => REPORTS_OPENED, "reports_diary" => REPORTS_WITH_DIARY,
      "report" => REPORT, "reports_made" => REPORTS_MADE_LIST,
      "profile" => PROFILE
    }.freeze

    # Markup a screen carries for the example to copy, not to show: one real
    # piece of the app's own page with the words that change left as
    # placeholders (SPEC §8.13). The example may clone one and fill it in; it may
    # not write markup of its own.
    #
    #   tag-block     what a day gains when it is tagged: its row of chips and the
    #                 small picker that goes with it
    #   period-month  the period box as the app draws it with "1 month" chosen
    #   experiment-row   the row a run starts as, with the words it is for left
    #                    to fill in
    #   experiment-line  the line the app draws above the card when a run starts
    #   questions-added  the desk's list of questions with one on it, and
    #   questions-asked  with that one ticked off, the words left to fill in
    #   share-composer-person, share-composer-device  the form a person or a
    #                    device is added in
    #   share-row-person, share-row-<icon>  the row a new link starts as, waiting,
    #                    with the name left to fill in
    #   share-invite     the panel that hands a person their invite
    #   share-device     the panel that hands a device its address and password
    #   share-setup-qr   what that panel shows once it is set up from another device
    TEMPLATES = {
      "diary" => %w[tag-block period-month],
      "diary_month" => %w[tag-block],
      "patterns" => %w[experiment-row experiment-line],
      "patterns_open" => %w[experiment-row experiment-line],
      "patterns_hide_stress" => %w[experiment-row experiment-line],
      "appointments" => %w[questions-added questions-asked],
      "appointments_kept" => %w[questions-added questions-asked],
      "profile" => %w[share-composer-person share-composer-device
                      share-row-person share-row-display share-row-phone share-row-watch share-row-tablet
                      share-invite share-device share-setup-qr]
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
