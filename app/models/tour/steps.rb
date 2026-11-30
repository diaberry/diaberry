module Tour
  # The seven steps, in order (SPEC §8.13). What each one says lives in `en.yml`
  # under `tour.steps.<key>`, drawn by the server; this is only the order and
  # the screen each starts on.
  module Steps
    Step = Data.define(:key, :screen)

    ALL = [
      Step.new("diary", "diary"),
      Step.new("day", "day"),
      Step.new("patterns", "patterns"),
      Step.new("therapy", "therapy"),
      Step.new("appointments", "appointments"),
      Step.new("reports", "reports"),
      Step.new("sharing", "profile")
    ].freeze

    class << self
      def total = ALL.size

      # The steps that have a saved screen to play on. Every step, once all of
      # them are built; until then the tour ends where the screens do.
      def available = ALL.select { Screens::NAMES.include?(it.screen) }
    end
  end
end
