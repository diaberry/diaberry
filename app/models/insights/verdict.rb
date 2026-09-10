module Insights
  # What a run did, and how sure we are (SPEC §8.4.3). A pure function, so the
  # job, the tests and the planted-effect suite share one arithmetic.
  #
  # A verdict has to *say something*. The two percentages alone would report
  # eight points whether or not eight points means anything — and at two weeks
  # it usually does not. So the interval decides whether it is a result, and
  # when it is not, the answer still names the numbers, how many of a hundred
  # replays came out ahead, and which run length would settle it. There are only
  # two states where the honest answer is "this one cannot be judged": the
  # sensor was off, or two changes landed within a week of each other.
  #
  # **Four verdicts, not six** (a maintainer decision): it worked, no difference,
  # went the other way, and a coin toss. Two more used to name a direction they
  # could not prove — measured against a planted change of *nothing at all*,
  # one of those directional badges came up on three runs in five, which is a
  # word put on noise.
  module Verdict
    T = Thresholds

    Result = Struct.new(:verdict, :reason, :before_pct, :since_pct, :delta,
                        :ci_low, :ci_high, :ahead_pct, :settles_days,
                        :before_days, :since_days, :coverage_before, :coverage_since,
                        :collided_with, keyword_init: true) do
      def unclear? = verdict == :unclear
      # The one verdict a longer run could still turn into a result.
      def so_far? = verdict == :coin_toss

      # Stored on the row as JSON. Floats to two decimals — a verdict is not a
      # measurement to four — and the counts whole.
      def to_h
        { verdict: verdict.to_s, reason: reason&.to_s,
          before_pct: round2(before_pct), since_pct: round2(since_pct), delta: round2(delta),
          ci_low: round2(ci_low), ci_high: round2(ci_high),
          ahead_pct: ahead_pct&.round, settles_days: settles_days,
          before_days: before_days, since_days: since_days,
          coverage_before: coverage_before, coverage_since: coverage_since,
          collided_with: collided_with }
      end

      private

      def round2(value) = value&.round(2)
    end

    # `before` and `since` are one entry per calendar day, `{ tir:, valid: }`.
    # A day counts when the sensor covered the watched window; the days it did
    # not are still in the array, because how many of them there were is the
    # thing the sensor gate is about.
    def self.compute(before:, since:, seed:, collision: nil)
      days = before.length
      kept_before = before.select { it[:valid] }.map { it[:tir] }
      kept_since = since.select { it[:valid] }.map { it[:tir] }

      result = Result.new(
        before_days: kept_before.length, since_days: kept_since.length,
        coverage_before: coverage(kept_before, days), coverage_since: coverage(kept_since, days),
        before_pct: kept_before.any? ? Stats.mean(kept_before) : nil,
        since_pct: kept_since.any? ? Stats.mean(kept_since) : nil)
      result.delta = difference(result)

      return blocked(result, :sensor) if thin?(kept_before, days) || thin?(kept_since, days)
      return blocked(result, :collision, collision) if collision

      judge(result, kept_before, kept_since, seed: seed, days: days)
    end

    # Fewer than three days in five, either side, and there is nothing to
    # compare — the days we can see are not a fair sample of the ones we cannot.
    def self.thin?(kept, days) = kept.length < T::VALID_DAY_SHARE * days
    private_class_method :thin?

    def self.coverage(kept, days) = (kept.length * 100.0 / days).round
    private_class_method :coverage

    def self.difference(result)
      return nil if result.before_pct.nil? || result.since_pct.nil?
      result.since_pct - result.before_pct
    end
    private_class_method :difference

    def self.blocked(result, reason, collision = nil)
      result.verdict = :unclear
      result.reason = reason
      result.collided_with = collision
      result
    end
    private_class_method :blocked

    def self.judge(result, kept_before, kept_since, seed:, days:)
      delta = result.delta
      result.ci_low, result.ci_high, result.ahead_pct =
        Stats.bootstrap_delta(kept_before, kept_since, seed: seed)

      # Four answers, and the fourth is an admission. A run that moved but did
      # not prove it used to be given a direction — "Looks better so far" —
      # and a direction nobody can stand behind says nothing (user report: "so far
      # are stupid... it tells me really nothing"). The lean is not thrown
      # away: it is in the sentence, as the number of replays that came out
      # ahead, where it reads as evidence rather than as a verdict.
      result.verdict =
        if delta >= T::VERDICT_POINTS && result.ci_low.positive? then :working
        elsif delta <= -T::VERDICT_POINTS && result.ci_high.negative? then :other
        elsif delta.abs < T::VERDICT_POINTS then :flat
        else :coin_toss
        end

      result.settles_days = settles(result, days) if result.so_far?
      result
    end
    private_class_method :judge

    # How long a run would have to be for an interval this wide to clear zero
    # for a difference this size. The spread of a mean shrinks with the square
    # root of the days, so the length needed grows with the square of how far
    # short the interval fell.
    def self.settles(result, days)
      half = (result.ci_high - result.ci_low) / 2
      needed = days * (half / result.delta.abs)**2
      T::RUN_LENGTHS.find { it > days && it >= needed }
    end
    private_class_method :settles
  end
end
