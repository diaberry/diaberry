module Zones
  # Files rows under the day the timeline now says, for a stretch of time
  # whose clock changed (SPEC §3.23, §4.4): a trip added, edited or removed, a
  # move, a midnight clock change the old rule filed on the wrong side.
  #
  # It only ever rewrites `day` and rebuilds `day_stats`. `measured_at`,
  # `occurred_at` and `sampled_at` are never touched, so any re-file can be
  # undone by another.
  class Refile
    # A clock change moves a day's edge by up to a day and a bit — the date
    # line is 25 hours, plus the summer hour either side — so the stretch a
    # change can reach is the stretch itself and this much each way.
    PAD = 27.hours

    TABLES = { GlucoseReading => :measured_at, Treatment => :occurred_at,
               OnBoardSample => :sampled_at }.freeze

    BATCH = 5_000

    attr_reader :moved

    # Every stretch where a clock went back across a midnight and held the
    # date, over the stored data (SPEC §4.4). The rule before the timeline
    # filed those readings under the previous date — in Santiago, Asunción,
    # Beirut, Cairo, Tehran and a few more, whose clocks go back at 24:00 —
    # and the migration that brought the timeline in runs this once. For a
    # zone with no such change there is nothing to do, and nothing is read.
    def self.held_stretches!(user: User.sole_user)
      zones = Timeline.for(user)
      return [] if zones.holds.empty?

      first, last = TABLES.flat_map { |model, column| [ model.minimum(column), model.maximum(column) ] }
                          .compact.minmax
      return [] if first.nil?

      zones.holds.select { it.to > first.to_i && it.from <= last.to_i }.flat_map do |hold|
        new(Time.at(hold.from), Time.at(hold.to), user: user, zones: zones).run.to_a
      end.uniq.sort
    end

    def initialize(from, to, user: User.sole_user, zones: nil)
      @from = from - PAD
      @to = to + PAD
      @user = user
      @zones = zones || Timeline.for(user)
      @moved = Hash.new(0)
    end

    # Returns the days whose aggregate was rebuilt. An account erased under it
    # is a stretch with nothing to file (SPEC §6.5): it stands down between
    # batches and rebuilds nothing.
    def run
      touched = Set.new
      TABLES.each { |model, column| touched.merge(refile(model, column)) }
      return Set.new if Account.gone?(@user)

      # Every day the stretch reaches, not only those that gained or lost a
      # row: its length and its hour buckets may have changed regardless.
      touched.merge(@zones.day_of(@from)..@zones.day_of(@to))
      touched.sort.each { DayStat.recompute(it, user: @user, zones: @zones) }
      touched
    end

    private

    # Read (id, time, day) in batches and move only the rows whose day
    # changed, one UPDATE per destination day — the same shape as the old
    # console move.
    def refile(model, column)
      days = Set.new
      model.where(column => @from..@to).in_batches(of: BATCH) do |batch|
        break if Account.gone?(@user)

        batch.pluck(:id, column, :day)
             .filter_map { |id, at, day| (wanted = @zones.day_of(at)) == day ? nil : [ id, day, wanted ] }
             .group_by(&:last)
             .each do |wanted, rows|
               model.where(id: rows.map(&:first)).update_all(day: wanted)
               days << wanted
               days.merge(rows.map { it[1] })
               @moved[model.table_name] += rows.length
             end
      end
      days
    end
  end
end
