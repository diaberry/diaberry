module Zones
  # The safety net under the time zone work (SPEC §4.4): a dry run that files
  # every stored row again with the timeline and recomputes every `day_stats`
  # row in memory, and says what would change. It writes nothing.
  #
  # After any re-file the answer must be zero: the save already did the work.
  class Verify
    EXAMPLES = 5
    # Columns that are bookkeeping rather than a number anything reads.
    IGNORED = %w[id created_at updated_at].freeze

    # `missing` is days that have rows and no aggregate: worth saying, and not
    # the timeline's doing — the seed leaves one before its first day, where
    # an adjustment from the evening before lands.
    Result = Data.define(:rows, :stats, :missing, :stale, :examples) do
      def clean? = rows.values.sum.zero? && stats.zero?
    end

    def initialize(user: User.sole_user, zones: nil, today: nil)
      @user = user
      @zones = zones || Timeline.for(user)
      @today = today || @zones.day_of(Time.current)
    end

    def run
      examples = []
      rows = Refile::TABLES.to_h do |model, column|
        [ model.table_name, misfiled(model, column, examples) ]
      end
      stats, missing, stale = stat_drift(examples)
      Result.new(rows: rows, stats: stats, missing: missing, stale: stale, examples: examples)
    end

    private

    def misfiled(model, column, examples)
      count = 0
      model.in_batches(of: Refile::BATCH) do |batch|
        batch.pluck(:id, column, :day).each do |id, at, day|
          wanted = @zones.day_of(at)
          next if wanted == day

          count += 1
          examples << "#{model.table_name} ##{id} at #{at.utc.iso8601}: filed #{day}, belongs on #{wanted}" if examples.length < EXAMPLES
        end
      end
      count
    end

    # Today is still filling, and a row computed for another target range is
    # waiting for its own recompute job (SPEC §3.7); neither is drift.
    def stat_drift(examples)
      drifted = 0
      stale = 0
      DayStat.find_each do |stat|
        next if stat.day == @today
        if stat.range_low_mgdl != @user&.low_mgdl || stat.range_high_mgdl != @user&.high_mgdl
          stale += 1
          next
        end

        wanted = DayStat.attributes_for(stat.day, user: @user, zones: @zones)
        stored = stat.attributes.except(*IGNORED)
        fresh = wanted && DayStat.new(wanted).attributes.except(*IGNORED)
        next if fresh == stored

        drifted += 1
        examples << drift_line(stat.day, stored, fresh) if examples.length < EXAMPLES
      end

      filed = Refile::TABLES.keys.flat_map { it.distinct.pluck(:day) }.uniq
      missing = (filed - DayStat.pluck(:day) - [ @today ]).sort
      missing.first(EXAMPLES).each { examples << "#{it}: has rows and no day_stats row" }
      [ drifted, missing.length, stale ]
    end

    def drift_line(day, stored, fresh)
      return "day_stats #{day}: has no rows any more" if fresh.nil?
      changed = stored.keys.reject { stored[it] == fresh[it] }
      "day_stats #{day}: #{changed.join(', ')} would change"
    end
  end
end
