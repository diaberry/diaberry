module Berry
  # What a restore says while it runs, and how far along the bar sits, read from
  # `Berry::Restore.progress` (SPEC §8.12.5). One place, for the two screens that
  # show it, so they cannot say different things about the same restore: the
  # profile's draws the words and the bar, and the setup screen takes the words
  # and when it has gone quiet (`sentence`, `quiet?`) and draws no bar at all.
  #
  # The long phase, the readings, carries most of the bar and moves with the rows
  # actually written; the others are short and sit where they are until they are
  # done. Nothing here invents progress: a phase that has not been reached is
  # not on the bar.
  module Beats
    SAYS = {
      "checking" => "Reading your backup.",
      "writing" => "Putting back what you wrote.",
      "filing" => "Bringing your readings across.",
      "refiling" => "Sorting your days by your time zones.",
      "totals" => "Adding up your days.",
      "finishing" => "Nearly there."
    }.freeze

    FROM = { "checking" => 4, "writing" => 10, "filing" => 12, "refiling" => 84,
             "totals" => 86, "finishing" => 98 }.freeze
    SPAN = { "filing" => 70, "totals" => 12 }.freeze

    # A minute with nothing said and the bar is taken away rather than left
    # running over a restore that may have stopped. A restore quiet for ten is
    # not running at all (`Restore::STALLED_AFTER`).
    QUIET_AFTER = 1.minute

    def self.sentence(progress) = SAYS.fetch(progress[:phase].to_s, SAYS["checking"])

    def self.percent(progress)
      phase = progress[:phase].to_s
      share = progress[:total].to_i.positive? ? [ progress[:done].to_f / progress[:total], 1.0 ].min : 0.0
      (FROM.fetch(phase, 4) + SPAN.fetch(phase, 0) * share).round
    end

    def self.quiet?(progress, now = Time.current) = now.to_f - progress[:at] > QUIET_AFTER
  end
end
