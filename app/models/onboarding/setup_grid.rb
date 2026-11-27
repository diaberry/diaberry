module Onboarding
  # The Diary, assembling itself while the first history arrives (SPEC §8.1).
  #
  # What the setup screen draws above its words: a small calendar of the
  # person's own last two weeks (or, when nothing is coming, this week), one tile
  # a day. Every number on a tile is a day the account really holds, read the
  # way the Diary reads it, so the two cannot disagree; **nothing is ever drawn
  # that is not in the `day_stats` table**, and a tile says "nothing here" only
  # once the walk has actually looked.
  #
  # This decides *what is true* of each day. How the days appear over time (the
  # queue, the fades, the ending) is the browser's (`setup_controller.js`).
  #
  # Tile states:
  #   filled   the day has readings
  #   empty    the walk has reached this day and found nothing
  #   waiting  not reached yet: a ghost, which breathes while the screen is
  #            really loading and goes still when it is not
  #   out      a day before today in an account nothing is coming for
  #
  # **The door rule.** Once the door is open (`outcome.enter?`) polling stops, so
  # nothing would ever resolve a ghost still waiting: the celebration would play
  # over a box that never fills. No tile is `waiting` then; every day without
  # data is `empty`, or `out`. It matters for real: a Trio with only its first
  # switch on sends status and treatments and never a reading, so it has been
  # heard, the door opens, and today has no data.
  class SetupGrid
    # About an hour at a five-minute cadence. Diary would say "100% so far" over
    # a day with one reading in it, which is the opposite of what this screen is
    # for: below this, today shows the newest reading itself and an empty bar.
    ENOUGH_FOR_A_PERCENTAGE = 12

    WEEKDAYS = %w[Mon Tue Wed Thu Fri Sat Sun].freeze

    Tile = Data.define(:date, :state, :today, :label, :pct, :note, :side, :segments) do
      def today? = today
      def filled? = state == :filled
    end

    # `leading` blanks push the first day under its weekday.
    attr_reader :tiles, :leading

    def initialize(user:, outcome:, today: Current.today, zones: Current.zones,
                   units: user.units, backfill: Nightscout::Backfill.progress,
                   restore: Berry::Restore.progress, now: Time.current)
      @outcome = outcome
      @today = today
      @zones = zones
      @units = units
      @backfill = backfill
      @restore = restore
      @now = now
      @import_wanted = SetupOutcome.import_wanted?(user, backfill)

      @stats = DayStat.for_window(fortnight).select { |_, stat| stat.any_readings? }
      @window = fortnight? ? fortnight : this_week
      @leading = (@window.start_date.wday + 6) % 7
      @tiles = build_tiles
    end

    def weekdays = WEEKDAYS

    # Whether the grid is the last two weeks, and not just this one.
    def fortnight? = @import_wanted || @restore.present? || history_before_today?

    private

    def fortnight = @fortnight ||= Window.new(end_date: @today, days: Window::DEFAULT_LENGTH, today: @today)

    # Monday to today: the part of the week there is.
    def this_week
      Window.new(start_date: @today - ((@today.wday + 6) % 7), days: 7, today: @today)
    end

    # An account that already holds days from before today (a Trio's first
    # connect sends everything it has stored) is shown them. Today's own
    # readings do not count: the first reading landing must not change what the
    # grid is, from this week to two.
    def history_before_today? = @stats.keys.any? { it < @today }

    # Something is on its way to fill the days, or has stopped on the way:
    # a walk that was asked for, or a restore that has not finished. A finished
    # restore has said everything it will.
    def coming?
      @import_wanted || (@restore.present? && @restore[:state] != "done")
    end

    def build_tiles
      @window.to_a.each_with_index.map do |date, index|
        stat = @stats[date]
        cell = Diary::DayCell.new(date: date, stat: stat, today: @today, units: @units,
                                  minutes_elapsed: (minutes_elapsed if date == @today),
                                  first_in_window: index.zero?)
        state = state_of(date, stat)
        pct, note, side, segments = state == :filled ? content_of(cell, stat) : [ nil, nil, nil, [] ]

        Tile.new(date: date, state: state, today: cell.today?, label: cell.date_label,
                 pct: pct, note: note, side: side, segments: segments)
      end
    end

    def state_of(date, stat)
      return :filled if stat
      return :out if date < @today && !coming?
      return :empty if @outcome.enter? || reached?(date)

      :waiting
    end

    # The walk asks 7-day windows backwards from when it started, and `days`
    # counts the days asked for. A date is reached when the edge of what has
    # been asked is inside it, or past it: `days` days asked reaches `days`
    # dates. The edge is taken from now rather than from the moment the job
    # started, which is a little later and so errs towards keeping a day
    # `waiting` — the side to be wrong on. A day that has been reached and
    # found empty still turns `filled` if the next window brings it something:
    # data always wins.
    def reached?(date)
      return false unless @backfill
      return true if @backfill[:state] == "done"

      asked = @backfill[:days].to_i
      asked.positive? && @zones.bounds(date).last > @now - (asked - 1).days
    end

    def content_of(cell, stat)
      if cell.today? && stat.readings_count < ENOUGH_FOR_A_PERCENTAGE
        newest = newest_reading_today
        return [ Glucose::Units.format(newest, units: @units), "now", nil, [] ] if newest
      end

      [ cell.tir_label, cell.tir_note, cell.off_side, cell.bar_segments ]
    end

    # The one raw read on this screen: the newest reading of today, an index
    # seek on one day (SPEC §8.1).
    def newest_reading_today
      GlucoseReading.on(@today).order(measured_at: :desc).limit(1).pick(:value_mgdl)
    end

    def minutes_elapsed = DayStat.minutes_elapsed(@today, @zones)
  end
end
