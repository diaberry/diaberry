module Diaberry
  # Moves the whole diary to a new home timezone (SPEC §3.4, §4.4): `day` is
  # denormalized onto every reading and treatment at import time, so changing
  # the zone means rewriting those columns and rebuilding every aggregate.
  # Rare, deliberate, console-only; the rake task diaberry:timezone is the
  # way in. Writing `users.timezone` moves the latest home with it (SPEC
  # §3.23), and the days are filed by the timeline that leaves.
  class TimezoneChange
    BATCH = 5_000

    def initialize(timezone, user: User.sole_user, out: $stdout)
      @zone = ActiveSupport::TimeZone[timezone.to_s]
      @timezone = timezone.to_s
      @user = user
      @out = out
    end

    def run
      raise ArgumentError, "#{@timezone.inspect} is not an IANA timezone name." if @zone.nil?
      raise ArgumentError, "There is no account yet." if @user.nil?
      return say("Already on #{@timezone}; nothing to do.") if @user.timezone == @timezone

      @user.update!(timezone: @timezone)
      @zones = Zones::Timeline.for(@user)
      rebucket(GlucoseReading, :measured_at)
      rebucket(Treatment, :occurred_at)
      rebucket(OnBoardSample, :sampled_at)
      rebuild_day_stats
      say "Done. The diary now lives in #{@timezone}."
      true
    end

    private

    def say(line) = @out.puts(line)

    # One pass per table: read (id, time) in batches, compute the day the time
    # falls on in the new zone, and update only the rows whose day moved —
    # most rows keep their day unless the shift crosses midnight for them.
    def rebucket(model, time_column)
      moved = 0
      model.in_batches(of: BATCH) do |batch|
        by_new_day = batch.pluck(:id, time_column, :day)
                          .filter_map { |id, at, old_day|
                            new_day = @zones.day_of(at)
                            [ new_day, id ] unless new_day == old_day
                          }
                          .group_by(&:first)
        by_new_day.each do |new_day, pairs|
          model.where(id: pairs.map(&:last)).update_all(day: new_day)
          moved += pairs.length
        end
      end
      say "#{model.table_name}: #{moved} rows moved to a different day."
    end

    # Every aggregate is stamped with the day boundaries it was computed over,
    # so all of them are stale now. Rebuild from the data rather than patching:
    # days can gain rows, lose rows, appear, or empty out entirely.
    def rebuild_day_stats
      DayStat.delete_all
      days = (GlucoseReading.distinct.pluck(:day) | Treatment.distinct.pluck(:day)).sort
      days.each_with_index do |day, index|
        DayStat.recompute(day, user: @user, zones: @zones)
        say "day_stats: #{index + 1} of #{days.length} rebuilt" if ((index + 1) % 200).zero?
      end
      say "day_stats: #{days.length} days rebuilt."
    end
  end
end
