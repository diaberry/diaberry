module Zones
  # Which clock the person was on at every moment, and so which day and which
  # hour every moment is filed and drawn under (SPEC §4.4).
  #
  # Built from `zone_periods`: a chain of homes, and trips laid over it. Before
  # a trip's arrival the home in force applies, from arrival until the return
  # the trip's zone, and after it home again.
  #
  # **A date never comes back.** A date starts the first moment the clock
  # you're on reaches its midnight and lasts until that clock first reaches
  # the next one — a running maximum of local wall time. So a flight west
  # makes a long day, a flight east a short one, and a date the clock jumps
  # over entirely has no hours at all. When a clock goes back (a return
  # flight, a move, the night summer time ends) the date it had reached
  # *holds* until the new clock catches up with it. The design's `tzDay` is
  # the reference implementation; this is a port of it.
  #
  # Two minutes, never mixed up (SPEC §4.4):
  # - the **clock minute**, what the wall said (0–1439), which hour-of-day
  #   statistics and the basal schedule read;
  # - the **elapsed minute**, since the day's start, which only a single
  #   day's chart draws on.
  #
  # With one home and no clock change at midnight — nearly everyone — every
  # answer here is exactly the `in_time_zone(user.timezone)` it replaced.
  class Timeline
    # A run of time on one clock: a home, or a trip. `from` and `to` are epoch
    # seconds, nil at the open ends.
    Stretch = Data.define(:zone, :city, :kind, :from, :to)

    # A stretch after a clock went back across a midnight, before the new
    # clock catches up with the date the old one had reached. That date holds.
    # `days` is the held date as days since the epoch.
    Hold = Data.define(:from, :to, :days) do
      def date = EPOCH + days
    end

    EPOCH = Date.new(1970, 1, 1)
    DAY = 86_400

    # Holds are worked out between these. Nothing Diaberry stores is older
    # than the first CGM, and nothing is planned eighty years out.
    SPAN = (Time.utc(1970).to_i...Time.utc(2100).to_i)

    # No zone is more than fourteen hours from UTC, so the moment a wall clock
    # first shows a given midnight is within this much of that midnight in UTC.
    SEARCH = 16 * 3600

    # A timeline with one home is the same object every time it is asked
    # for, so it is built once per zone for the life of the process.
    SINGLES = Concurrent::Map.new
    TRANSITIONS = Concurrent::Map.new

    class << self
      def for(user = Current.user)
        return single(user&.timezone) if user.nil?

        periods = ZonePeriod.all.to_a
        homes, trips = periods.partition(&:home?)
        return single(user.timezone) if homes.length <= 1 && trips.empty?

        homes = [ ZonePeriod.new(kind: "home", zone: user.timezone, city: ZonePeriod.city_for(user.timezone)) ] if homes.empty?
        new(homes: homes.map { { zone: it.zone, city: it.city, from: it.starts_at&.to_i } },
            trips: trips.map { { zone: it.zone, city: it.city, from: it.starts_at.to_i, to: it.ends_at.to_i } })
      end

      # One home, forever: what a zone name meant before trips existed.
      def single(zone)
        name = zone.presence || "UTC"
        name = "UTC" if ActiveSupport::TimeZone[name].nil?
        SINGLES.compute_if_absent(name) do
          new(homes: [ { zone: name, city: ZonePeriod.city_for(name), from: nil } ])
        end
      end

      # Callers that were handed a zone name (a test, a job with no request)
      # get the one-home timeline for it.
      def coerce(value)
        case value
        when Timeline then value
        when ActiveSupport::TimeZone then single(value.tzinfo.name)
        else single(value.to_s)
        end
      end

      # Every clock change a zone ever makes inside `SPAN`, as
      # `[epoch, offset_after]`, from tzinfo once per process.
      def transitions(name)
        TRANSITIONS.compute_if_absent(name) do
          ActiveSupport::TimeZone[name].tzinfo
            .transitions_up_to(Time.at(SPAN.end).utc, Time.at(SPAN.begin).utc)
            .map { [ it.timestamp_value, it.offset.observed_utc_offset ] }.freeze
        end
      end
    end

    # A place the clock changed: a flight or a move (a stretch edge between
    # two zones), for the diary's plane and the day view's marker.
    Event = Data.define(:at, :before, :after) do
      def flight? = before.kind == :trip || after.kind == :trip
      def home? = after.kind == :home
    end

    attr_reader :stretches, :holds

    def initialize(homes:, trips: [])
      @stretches = build_stretches(homes, trips)
      @starts = @stretches.map { it.from || -Float::INFINITY }
      @pieces = offset_pieces
      @piece_starts = @pieces.map(&:first)
      @holds = build_holds
      @hold_starts = @holds.map(&:from)
      @fast = @stretches.one? && @holds.empty?
      @home = @stretches.first.zone if @fast
    end

    # Nothing but one clock that never goes back over a midnight.
    def simple? = @fast

    # ---- one moment --------------------------------------------------------

    def stretch_at(time) = @stretches[@starts.bsearch_index { it > time.to_i }&.pred || -1]

    # The zone in force at a moment, as an ActiveSupport::TimeZone.
    def zone_at(time) = @fast ? @home : stretch_at(time).zone

    def city_at(time) = stretch_at(time).city

    def offset_at(time) = time.in_time_zone(zone_at(time)).utc_offset

    # The date a moment is filed under: the date the running clock had
    # reached (SPEC §4.4).
    def day_of(time)
      return time.in_time_zone(@home).to_date if @fast

      hold = hold_at(time.to_i)
      return hold.date if hold
      time.in_time_zone(stretch_at(time).zone).to_date
    end

    # What the wall clock said, 0–1439. Not held: on a stretch where the date
    # holds, the clock on the wall really does say 21:00.
    def clock_minute(time)
      local = time.in_time_zone(zone_at(time))
      local.hour * 60 + local.min
    end

    # The offset in force at `epoch` in seconds, and the epoch it stops being
    # in force — so a caller walking thousands of ordered readings asks once
    # per clock change rather than once per reading (`Glucose::Slots`).
    def offset_run(epoch)
      stretch = @fast ? nil : stretch_at(epoch)
      zone = @fast ? @home : stretch.zone
      period = zone.tzinfo.period_for_utc(Time.at(epoch).utc)
      [ period.observed_utc_offset,
        [ period.ends_at&.to_i || Float::INFINITY, stretch&.to || Float::INFINITY ].min ]
    end

    # ---- one date ----------------------------------------------------------

    # `[T0, T1)`: the first moments the running clock reaches this date's
    # midnight and the next one's. Equal on a date the clock jumped over.
    def bounds(date)
      if @fast
        return [ date.in_time_zone(@home).beginning_of_day, (date + 1).in_time_zone(@home).beginning_of_day ]
      end

      [ date, date + 1 ].map do |day|
        at = Time.at(first_reaching((day - EPOCH).to_i * DAY)).utc
        at.in_time_zone(zone_at(at))
      end
    end

    # How long the date lasted: 1440 on an ordinary day, 1380 or 1500 when
    # the clocks change, anything from 0 to about 2,900 around a flight.
    # Everything that divides by it must survive a 0.
    def minutes(date)
      first, last = bounds(date)
      ((last - first) / 60).round
    end

    # Whether the clock kept one offset all date long, so elapsed and clock
    # minutes are the same number throughout.
    def steady?(date)
      first, last = bounds(date)
      offset_run(first.to_i).last >= last.to_i
    end

    # The whole date, drawn: its segments, its jump, its ticks (SPEC §8.3).
    def day(date) = Day.new(self, date)

    # Every offset change from `from` to `to`, both ends included, as
    # `[epoch, offset_before, offset_after]` in seconds.
    def changes_between(from, to)
      first = [ @piece_starts.bsearch_index { it >= from } || @pieces.length, 1 ].max
      (first...@pieces.length).take_while { @pieces[it].first <= to }
                              .map { [ @pieces[it].first, @pieces[it - 1].last, @pieces[it].last ] }
    end

    # The edge between two stretches on different clocks at `epoch`, or nil.
    def event_at(epoch)
      index = @starts.index(epoch)
      return nil if index.nil? || index.zero?

      before, after = @stretches[index - 1], @stretches[index]
      Event.new(at: epoch, before: before, after: after) unless before.zone.tzinfo.name == after.zone.tzinfo.name
    end

    # Flights, by the date the clock before them showed as the plane left
    # (the diary's ✈, SPEC §8.2).
    def flights
      @flights ||= @starts.drop(1).filter_map { |epoch| event_at(epoch) }.select(&:flight?).map do |event|
        [ Time.at(event.at - 1).in_time_zone(event.before.zone).to_date, event ]
      end
    end

    private

    def hold_at(epoch)
      index = @hold_starts.bsearch_index { it > epoch }&.pred || (@holds.length - 1)
      return nil if index.negative?

      hold = @holds[index]
      hold if epoch >= hold.from && epoch < hold.to
    end

    # The first epoch second at which the running clock shows `midnight`
    # (itself epoch seconds of local wall time). The running clock only moves
    # forward, so it is a binary search.
    def first_reaching(midnight)
      (midnight - SEARCH..midnight + SEARCH).bsearch do |epoch|
        hold = hold_at(epoch)
        hold ? hold.days * DAY >= midnight : epoch + offset_run(epoch).first >= midnight
      end
    end

    # Homes chain end to end; trips cover them. A trip that runs into the
    # next is cut at its start, and so is one that runs past a move.
    def build_stretches(homes, trips)
      homes = homes.sort_by { it[:from] || -Float::INFINITY }
      moves = homes.drop(1).map { it[:from] }
      trips = trips.sort_by { it[:from] }.each_cons(2).map { |trip, following|
        trip.merge(to: [ trip[:to], following[:from] ].min)
      }.push(trips.max_by { it[:from] }).compact
      trips = trips.map { |trip|
        cut = moves.select { it > trip[:from] && it < trip[:to] }.min
        cut ? trip.merge(to: cut) : trip
      }.select { it[:to] > it[:from] }

      edges = (moves + trips.flat_map { [ it[:from], it[:to] ] }).uniq.sort
      starts = [ nil, *edges ]
      pieces = starts.each_with_index.map do |from, index|
        at = from || -Float::INFINITY
        place = trips.find { at >= it[:from] && at < it[:to] }
        kind = place ? :trip : :home
        place ||= homes.reverse.find { (it[:from] || -Float::INFINITY) <= at } || homes.first
        { zone: place[:zone], city: place[:city], kind: kind, from: from, to: starts[index + 1] }
      end

      pieces.chunk_while { |a, b| a.values_at(:zone, :city, :kind) == b.values_at(:zone, :city, :kind) }
            .map { |run| Stretch.new(zone: ActiveSupport::TimeZone[run.first[:zone]], city: run.first[:city],
                                     kind: run.first[:kind], from: run.first[:from], to: run.last[:to]) }
    end

    # Every change of offset inside `SPAN`, as `[epoch, offset]` pieces, and
    # from them the stretches where a clock that went back has not yet caught
    # up with the date it had shown. Only those that cross a midnight are
    # kept: a clock going back from 03:00 to 02:00 changes no date.
    def build_holds
      pieces = @pieces
      holds = []
      reached = nil
      pieces.each_with_index do |(start, offset), index|
        next if index.zero?

        # What the clock before showed as it stopped: counted as reached, so
        # a clock that goes back at midnight has shown the new date (SPEC
        # §4.4) and the hour it repeats is filed under it.
        reached = [ reached, start + pieces[index - 1].last ].compact.max
        wall = start + offset
        next unless reached > wall && reached.div(DAY) != wall.div(DAY)

        stop = [ reached - offset, pieces[index + 1]&.first || SPAN.end ].min
        holds << Hold.new(from: start, to: stop, days: reached.div(DAY))
      end
      holds
    end

    def offset_pieces
      pieces = []
      @stretches.each do |stretch|
        from = [ stretch.from || SPAN.begin, SPAN.begin ].max
        to = [ stretch.to || SPAN.end, SPAN.end ].min
        next if from >= to

        name = stretch.zone.tzinfo.name
        pieces << [ from, stretch.zone.tzinfo.period_for_utc(Time.at(from).utc).observed_utc_offset ]
        self.class.transitions(name).each { |at, offset| pieces << [ at, offset ] if at > from && at < to }
      end
      pieces.chunk_while { |a, b| a.last == b.last }.map(&:first)
    end
  end
end
