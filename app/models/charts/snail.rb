module Charts
  # The Time machine's snail (SPEC §8.4.8): a spiral with one turn a year,
  # January on the left, today at its outer end, in a box whose middle is
  # (220, 220). Geometry only: what colour a month is belongs to whoever draws.
  #
  # One snail shows three calendar years at most, so a longer history has one
  # drawing for every year the three can end with, and moving them never needs
  # a drawing that was not sent.
  class Snail
    CENTRE = 220.0
    # The widest a turn gets, and the radius three years of turns reach.
    PITCH = 36.0
    TURNS = 110.0
    REACH = 190.0
    INNERMOST = 70.0
    # The gap between two turns.
    GAP = 4.0
    # A turn counts as reaching a quarter when it stops this little short.
    NEARLY = 0.03
    # The four quarters a season's name sits at, from the left round: how the
    # lettering is turned there and how far outside the turn it stands.
    QUARTERS = [ [ -90, 11 ], [ 0, 11 ], [ 90, 11 ], [ 0, 20 ] ].freeze
    # The room a season's name and "now" need between their middles, in turns.
    ROOM = 0.055
    # A piece reaches this far past its end, so no hairline shows between two.
    SEAM = 0.0016
    # The shortest stretch there is to see, in years: about eight days.
    SLIVER = 0.022
    # How tall the drawing is on a computer, and the widest it gets there.
    HEIGHT_PX = 276.0
    WIDEST_PX = 403.0

    Piece = Data.define(:year, :month, :d)
    # `aside` is where the year's name goes while a month under it is open.
    Pill = Data.define(:year, :x, :y, :aside)
    Tick = Data.define(:x1, :x2)
    # A word at (x, y), turned `turn` degrees about it.
    Word = Data.define(:x, :y, :turn)
    # `mark` is the short line from the end to the word, when there is room.
    Now = Data.define(:mark, :word)

    # The last year of every three a snail can show.
    def self.windows(first:, last:) = last - first > 2 ? ((first + 2)..last).to_a : [ last ]

    # The window that shows `year` when nothing says otherwise: the newest, or
    # for an older year the one that ends with it.
    def self.window_for(year, first:, last:)
      return last unless last - first > 2 && year < last - 2

      [ year, first + 2 ].max
    end

    # The fixed three a phone shows a year in, counted back from this one. Each
    # is one of the windows, so a phone needs no drawing of its own.
    def self.group_for(year, first:, last:)
      return last unless last - first > 2

      [ first + 2, last - (3 * ((last - year) / 3)) ].max
    end

    # Where the year row's arrows go from a window, three years at a time: the
    # year each one chooses and its window, or nil at an end.
    def self.older(window, first:)
      year = window - 3
      [ year, [ first + 2, year ].max ] if year >= first
    end

    # From the oldest window the way forward is in threes counted back from the
    # newest year, so it ends on that year.
    def self.newer(window, first:, last:)
      return if window >= last

      year = window <= first + 2 ? last - (3 * (((last - window) / 3.0).ceil - 1)) : [ last, window + 3 ].min
      [ year, year ]
    end

    # Where a date begins, in years: its place in a leap year, so the same date
    # is at the same angle on every turn.
    def self.position(date) = date.year + (Date.new(2000, date.month, date.day).yday - 1) / 366.0

    attr_reader :first_day, :today, :last_year

    def initialize(first_day:, today:, last_year: today.year)
      @first_day = first_day
      @today = today
      @last_year = last_year

      long = today.year - first_day.year > 2
      @starts = long ? [ first_day, Date.new(last_year - 2, 1, 1) ].max : first_day
      @early = !long && first_day > Date.new(today.year - 2, 1, 1)
      @shape_starts = early? ? Date.new(today.year - 2, 1, 1) : @starts
      @ends = last_year < today.year ? Date.new(last_year, 12, 31) : today

      @t0 = position(@shape_starts)
      @t1 = end_of(@ends)
      span = (@ends - @shape_starts + 1).to_i / 365.25
      @pitch = [ PITCH, TURNS / span ].min
      @base = [ INNERMOST, REACH - span * @pitch ].max
    end

    # Under three years the snail already has its full shape, dotted up to the
    # first day.
    def early? = @early
    def past? = last_year < today.year

    # The years with history that this drawing shows.
    def years = ([ @shape_starts.year, first_day.year ].max..@ends.year).to_a

    def thickness = (@pitch - GAP).round(2)

    # One per month from the first day shown, the empty ones included.
    def pieces
      @pieces ||= months.map do |month|
        from = [ position(month), position(@starts) ].max
        to = [ end_of(month.end_of_month) + SEAM, @t1 ].min
        from = [ from, to - SLIVER ].min if (@ends - @starts).to_i < 7

        Piece.new(year: month.year, month: month.month, d: sector(from, to))
      end
    end

    # The dotted edges around the part from before the first day.
    def track
      return unless early?

      first = position(first_day)
      half = @pitch / 2
      "M#{edge(@t0, first, half)}M#{edge(@t0, [ @t0 + 1, first ].min, -half)}" \
        "M#{at(@t0, radius(@t0) - half)}L#{at(@t0, radius(@t0) + half)}"
    end

    # The line the snail draws itself along, the first time it is seen.
    def spine = ("M#{edge(@t0 - 0.012, @t1 + 0.004, 0)}" if early?)
    def spine_width = (@pitch + 2).round(2)

    # A white cut across the turn where each year begins.
    def ticks
      years.filter_map do |year|
        next unless Date.new(year, 1, 1) >= @shape_starts

        radius = radius(year.to_f)
        Tick.new(x1: (CENTRE - radius - thickness / 2).round(1), x2: (CENTRE - radius + thickness / 2).round(1))
      end
    end

    # Each year's name on its own turn, at the top, or on what there is of it.
    def pills
      return [] if first_day.year == today.year

      years.map do |year|
        from = [ @t0, year.to_f ].max
        to = [ year + 1.0, @t1 ].min
        place = year + 0.285
        place = from + [ 0.09, (to - from) / 2 ].min if place < from || place > to - 0.02

        x, y = point(place, radius(place))
        Pill.new(year: year, x: x.round(1), y: y.round(1), aside: aside(year, place))
      end
    end

    # The word "now" at the outer end. A past group of years has none. Where a
    # season's name is close by there is no room for the mark, and the word is
    # written round the ring like the name.
    def now
      return if past?

      quarter = (@t1 % 1 * 4).round
      return beside(quarter) if (@t1 % 1 - quarter / 4.0).abs < ROOM

      x1, y1 = point(@t1, outer + 4)
      x2, y2 = point(@t1, outer + 13)
      x, y = point(@t1, outer + 27)

      Now.new(mark: [ x1, y1, x2, y2 ].map { it.round(1) }, word: Word.new(x: x.round(1), y: (y + 4).round(1), turn: 0))
    end

    # The four season names, from the left round. Each hugs the outermost turn
    # on its own side, and slides along it when "now" is where it would be.
    def seasons
      QUARTERS.each_with_index.map do |(turn, clear), index|
        quarter = index / 4.0
        shift = make_way(quarter)

        word(quarter + shift, reach(quarter) + clear, turn + shift * 360)
      end
    end

    # Cropped tight around the snail and its four season names.
    def view_box
      from = (CENTRE - outer - 24).round(1)

      [ from, from, width.round(1), height.round(1) ]
    end

    # The box without the season names, for the small snail a phone's header
    # shrinks to.
    def tight_box
      from = (CENTRE - outer - 8).round(1)
      size = (2 * (outer + 8)).round(1)

      [ from, from, size, size ]
    end

    # The size it is drawn at on a computer, and how many of the box's units
    # one pixel is there, which is what its lettering is sized by.
    def width_px = [ WIDEST_PX, HEIGHT_PX * width / (reach(0.75) + reach(0.25) + 23) ].min.round
    def height_px = (width_px * height / width).round
    def unit = width / width_px

    private

    def width = 2 * (outer + 24)
    def height = outer + reach(0.75) + 48

    def outer = radius(position(@ends)) + thickness / 2

    def word(t, radius, turn)
      x, y = point(t, radius)
      Word.new(x: x.round(1), y: y.round(1), turn: turn.round(1))
    end

    def beside(quarter)
      turn, clear = QUARTERS[quarter % 4]

      Now.new(mark: nil, word: word(@t1, outer + clear, turn + (@t1 % 1 - quarter / 4.0) * 360))
    end

    # How far a season's name slides, in turns, to leave the end its room.
    def make_way(quarter)
      return 0 if past?

      gap = (@t1 - quarter + 0.5) % 1 - 0.5
      return 0 if gap.abs >= ROOM

      gap.positive? ? gap - ROOM : gap + ROOM
    end

    # The radius of the outermost turn a quarter of the way round (0 is left,
    # 0.25 the top), counting a turn that is all but there.
    def reach(quarter) = radius([ @t0, (@t1 - quarter + NEARLY).floor + quarter ].max) + thickness / 2

    def months
      months = []
      month = @starts.beginning_of_month
      while month <= @ends
        months << month
        month = month.next_month
      end
      months
    end

    def position(date) = self.class.position(date)
    def end_of(date) = position(date + 1)

    def radius(t) = @base + (t - @t0) * @pitch
    def angle(t) = (t % 1) * 2 * Math::PI - Math::PI

    def point(t, radius) = [ CENTRE + radius * Math.cos(angle(t)), CENTRE + radius * Math.sin(angle(t)) ]
    def at(t, radius) = xy(*point(t, radius))
    def xy(x, y) = "#{x.round(1)} #{y.round(1)}"

    def aside(year, place)
      (1..12).filter_map do |number|
        month = Date.new(year, number, 1)
        after = end_of(month.end_of_month)
        next unless place > position(month) - 0.05 && place < after + 0.05

        x, y = point(after + 0.07, radius(after + 0.07))
        [ number, [ x.round(1), y.round(1) ] ]
      end.to_h
    end

    def sector(from, to)
      half = thickness / 2
      "M#{edge(from, to, half)}L#{edge(to, from, -half)}Z"
    end

    # The spiral from one place to another, `off` outside its middle line, as
    # one cubic per month or less: a month is thirty degrees, where a cubic is
    # exact to a hair and a tenth the length of a run of points.
    def edge(from, to, off)
      steps = [ ((to - from).abs * 12).ceil, 1 ].max
      step = (to - from) / steps

      path = at(from, radius(from) + off)
      steps.times do |i|
        a = from + step * i
        b = a + step
        ax, ay = point(a, radius(a) + off)
        bx, by = point(b, radius(b) + off)
        adx, ady = slope(a, off)
        bdx, bdy = slope(b, off)

        path << "C#{xy(ax + adx * step / 3, ay + ady * step / 3)} " \
                "#{xy(bx - bdx * step / 3, by - bdy * step / 3)} #{xy(bx, by)}"
      end
      path
    end

    # How fast the spiral moves, per year, at a place on it.
    def slope(t, off)
      turn = 2 * Math::PI
      r = radius(t) + off
      cos, sin = Math.cos(angle(t)), Math.sin(angle(t))

      [ @pitch * cos - r * turn * sin, @pitch * sin + r * turn * cos ]
    end
  end
end
