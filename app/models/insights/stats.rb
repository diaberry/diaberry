module Insights
  # The arithmetic behind a verdict (SPEC §8.4.3). No new gem: the quantile is
  # `Glucose::Stats`' own, and the random numbers come from
  # `Diaberry::SeededRandom`, already app code through `Diaberry::DayLength`.
  module Stats
    # The caller guarantees a non-empty list — a rule that cannot fill its
    # template does not fire, so there is nothing to defend against here.
    def self.mean(values) = values.sum.to_f / values.length

    def self.median(values) = Glucose::Stats.quantile(values.sort, 0.5)

    # A 90% percentile bootstrap interval for mean(since) − mean(before), plus
    # the share of replays in which the since side came out ahead.
    #
    # Two weeks of days cannot tell eight points from an ordinary swing, and a
    # difference of two means will not say so. Resampling the days that
    # actually happened will: replay them two thousand times, and the interval
    # is how much of that spread lies on each side of zero.
    #
    # Seeded with the experiment's own id, so the same run always gets the same
    # answer — a verdict that moved when you reloaded the page would be no
    # verdict at all. The draw order is part of the contract: every before-side
    # draw, then every since-side draw, index `(next_float × n).floor`.
    def self.bootstrap_delta(before, since, seed:, resamples: Thresholds::VERDICT_RESAMPLES,
                             level: Thresholds::VERDICT_LEVEL)
      rng = Diaberry::SeededRandom.new(seed)
      deltas = Array.new(resamples) do
        b = Array.new(before.length) { before[(rng.next_float * before.length).floor] }
        s = Array.new(since.length)  { since[(rng.next_float * since.length).floor] }
        mean(s) - mean(b)
      end

      ahead = deltas.count { it > 0 }
      deltas.sort!
      tail = (1.0 - level) / 2
      [ Glucose::Stats.quantile(deltas, tail), Glucose::Stats.quantile(deltas, 1.0 - tail),
        ahead * 100.0 / resamples ]
    end
  end
end
