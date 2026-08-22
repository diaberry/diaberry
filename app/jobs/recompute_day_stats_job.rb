# Recomputes the aggregate rows that no longer match the user's target range,
# in batches at low priority. Screens tolerate briefly-stale rows (SPEC §3.7).
class RecomputeDayStatsJob < ApplicationJob
  queue_as :low

  BATCH = 200

  def perform
    user = User.sole_user
    return if user.nil?

    loop do
      days = DayStat.stale_for(user.low_mgdl, user.high_mgdl).limit(BATCH).pluck(:day)
      break if days.empty?
      days.each { DayStat.recompute(it, user: user) }
    end
  end
end
