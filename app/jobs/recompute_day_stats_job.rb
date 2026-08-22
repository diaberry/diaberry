# Recomputes the aggregate rows that no longer match the user's target range,
# in batches at low priority. Screens tolerate briefly-stale rows (SPEC §3.7).
class RecomputeDayStatsJob < ApplicationJob
  queue_as :low

  BATCH = 200

  # 50 batches is ~27 years of days — no honest pass ever needs that many. The
  # cap exists for one adversary: an import running concurrently with an older
  # target range in hand keeps re-writing rows this loop just fixed, and an
  # uncapped loop would spin against it for the whole import.
  MAX_BATCHES = 50

  def perform
    user = User.sole_user
    return if user.nil?

    MAX_BATCHES.times do
      days = DayStat.stale_for(user.low_mgdl, user.high_mgdl).limit(BATCH).pluck(:day)
      return if days.empty?
      days.each { DayStat.recompute(it, user: user) }
    end

    # Still stale at the cap: stand down and finish after the import has.
    self.class.set(wait: 10.minutes).perform_later
  end
end
