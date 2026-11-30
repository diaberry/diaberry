module Tour
  # The seven steps, in order (SPEC §8.13). What each one says lives in `en.yml`
  # under `tour.steps.<key>`, drawn by the server; this is only the order, the
  # screen each starts on, and where a press on a marked thing may lead: `hops`
  # maps the name a copy marks (`data-tour`) to the screen it opens, for what the
  # cursor and a person may follow. Whatever is not listed goes nowhere.
  module Steps
    Step = Data.define(:key, :screen, :hops) do
      def initialize(key:, screen:, hops: {}) = super
    end

    ALL = [
      Step.new("diary", "diary"),
      # Starts on the Diary and opens a day; from the day, back is the Diary.
      Step.new("day", "diary", { "day-open" => "day", "back" => "diary" }),
      # Opens the first claim and shuts it again; hides the stress days and shows
      # them again.
      Step.new("patterns", "patterns", {
        "pattern-open" => "patterns_open", "pattern-shut" => "patterns",
        "hide-stress" => "patterns_hide_stress", "show-stress" => "patterns"
      }),
      # Opens Devices and one of its rows, and shuts them again; the change is
      # recorded by the press that saves it (`tour_fakes`).
      Step.new("therapy", "therapy", {
        "section-open" => "therapy_devices", "section-shut" => "therapy",
        "row-open" => "therapy_row", "cancel" => "therapy_devices"
      }),
      Step.new("appointments", "appointments"),
      # Opens the list of parts and shuts it, switches the Diary on and off; making
      # the report and going back to the list are the example's own (`tour_fakes`).
      Step.new("reports", "reports", {
        "details-open" => "reports_open", "details-shut" => "reports",
        "diary-on" => "reports_diary", "diary-off" => "reports_open",
        "back" => "reports_made"
      }),
      Step.new("sharing", "profile")
    ].freeze

    class << self
      def total = ALL.size

      # The steps that have a saved screen to play on: all seven, and a step added
      # here before its screen is drawn is left out until it has one, so that the
      # tour never ends on a step with nothing to show.
      def available = ALL.select { Screens::NAMES.include?(it.screen) }
    end
  end
end
