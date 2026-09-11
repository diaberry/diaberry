class BackfillHourlyDayVectors < ActiveRecord::Migration[8.1]
  # `hourly` (SPEC §3.7) arrived as a nullable column that only the next
  # recompute of a row would fill, with `bin/rails diaberry:recompute_all` as
  # the manual way to hurry it. An install updating from 1.0.1 has every one
  # of its days in that state, and `:stable` promises an update that never
  # needs a human (SPEC §13.4) — so the rows are recomputed here, once, on
  # the way through. Newest first, because those are the days every screen
  # and every experiment reads; about 8 ms a day on a laptop, so five years
  # is tens of seconds and a fresh install, or one already recomputed, is
  # instant. Idempotent: a row with a vector is left alone, and the rake task
  # still repeats the pass if this one dies halfway.
  def up
    user = User.sole_user
    days = DayStat.where(hourly: nil).order(day: :desc).pluck(:day)
    return say "no day vectors to backfill" if user.nil? || days.empty?

    say_with_time "recomputing #{days.length} day vectors" do
      days.each { |day| DayStat.recompute(day, user: user) }
      days.length
    end
  end

  # The vectors are what the readings already said; there is nothing to put
  # back.
  def down
    say "day vectors are derived from readings; nothing to undo"
  end
end
