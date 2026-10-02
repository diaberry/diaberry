module Zones
  # The "Change time zone" window (SPEC §8.8), as one form that grows as it is
  # answered: where, then travelling or moved, then when. Its whole state is
  # the query string — `tz[zone]`, `tz[kind]`, `tz[a]`, `tz[b]`, the times and
  # which calendar is open — so every chip is a link that re-renders the
  # window's frame and nothing needs client state, the period dialog's way.
  #
  # All of the window's logic is here, not in the view: the design's
  # `tzVals`, word for word. `attributes` is what a save writes.
  class Draft
    KEYS = %w[mode id zone city kind a at b bt cal_a cal_b].freeze

    # What "Start of the day" is: the hour an arrival, a return or a move counts
    # from when no time is chosen. Midnight read as "start of the day" meant
    # nothing to anyone who landed in the afternoon; nine in the morning is when
    # a day starts for most people, and the option says so in brackets.
    START_OF_DAY = 9 * 60

    Kind = Data.define(:id, :title, :sub, :on)
    Chip = Data.define(:label, :on, :params)
    Cell = Data.define(:label, :date, :on, :today, :off, :params)
    Calendar = Data.define(:label, :previous, :following, :cells)
    Field = Data.define(:key, :question, :date, :chips, :calendar, :time, :times)

    attr_reader :zone, :city

    def self.of(params, **options) = new(params.to_h.slice(*KEYS).transform_values(&:to_s), **options)

    def initialize(values, user: Current.user, today: Current.today)
      @values = values.to_h.transform_keys(&:to_s).slice(*KEYS).compact_blank
      @user = user
      @today = today
      @periods = ZonePeriod.all.to_a
      @period = @periods.find { it.trip? && it.id.to_s == @values["id"] } if edit?
      @zone = @period&.zone || (@values["zone"] if ActiveSupport::TimeZone[@values["zone"].to_s])
      @city = @period&.city || (Places.city_for(@zone, @values["city"]) if @zone)
    end

    def values = @values

    # The draft with some keys changed, for a link; nil takes a key out.
    def params_with(**changes)
      merged = @values.merge(changes.transform_keys(&:to_s)).compact_blank
      { tz: merged.presence || { "mode" => "new" } }
    end

    def edit? = @values["mode"] == "edit"
    def period = @period

    def home_zone = @user.timezone
    def home = ZonePeriod.city_for(home_zone).then { home_row&.city || it }

    def title = edit? ? t("edit_title", city: city) : t("title")

    # ---- where ------------------------------------------------------------

    def city_chosen? = @zone.present?

    def can_change_city? = !edit?

    def city_now
      delta = Words.delta(@zone, home_zone)
      if delta == I18n.t("zones.profile.same_time")
        t("city_same", time: Words.now_in(@zone), home: home)
      else
        t("city_now", time: Words.now_in(@zone), delta: delta, home: home)
      end
    end

    # Earlier trip and home cities, for an empty search.
    def recent
      seen = {}
      @periods.sort_by { -(it.starts_at || Time.at(0)).to_i }.filter_map do |row|
        next if row.city == home || seen[row.city]
        seen[row.city] = true
        Places::Place.new(name: row.city, zone: row.zone, sub: Places.region(row.zone), city: row.city, kind: :city)
      end.first(5)
    end

    # ---- travelling, or moved --------------------------------------------

    def show_kind? = city_chosen? && !edit?

    def kind = edit? ? "trip" : @values["kind"].presence_in(%w[trip move])

    def kinds
      [ Kind.new(id: "trip", title: t("trip"), sub: t("trip_sub", home: home), on: kind == "trip"),
        Kind.new(id: "move", title: t("move"), sub: t("move_sub", city: city || t("move_sub_blank")),
                 on: kind == "move") ]
    end

    # ---- when -------------------------------------------------------------

    def show_when? = city_chosen? && kind.present?

    def fields
      case kind
      when "trip" then [ field("a", t("arrive")), field("b", t("back"), min: date("a")) ]
      when "move" then [ field("a", t("moved")) ]
      else []
      end
    end

    # ---- the footer -------------------------------------------------------

    def show_foot? = show_when?

    def ready? = problem.nil? && summary.present?

    def problem = judge.first
    def summary = judge.last

    # What Save writes (SPEC §3.23): instants resolved the way the timeline
    # reads them — arrival in the trip's zone, return in the home zone in
    # force then, a move in the new zone (D3).
    def attributes
      return nil unless ready?

      base = { zone: @zone, city: @city, starts_at: starts_at, start_minute: minute("at") }
      return base.merge(kind: "home") if kind == "move"
      base.merge(kind: "trip", ends_at: ends_at, end_minute: minute("bt"))
    end

    def starts_at = local(ActiveSupport::TimeZone[@zone], date("a"), minute("at"))

    def ends_at
      day = date("b")
      return nil if day.nil?

      homes.reverse_each do |row|
        at = local(ActiveSupport::TimeZone[row.zone], day, minute("bt"))
        return at if row.starts_at.nil? || row.starts_at <= at
      end
      local(ActiveSupport::TimeZone[home_zone], day, minute("bt"))
    end

    # The trip the move ends, if one is running on its date (D5).
    def trip_during_move
      day = date("a")
      trips.find { dates_of(it).then { |from, to| from < day && to > day } } if day
    end

    private

    def t(key, **vars) = I18n.t("zones.window.#{key}", **vars)

    def trips = @periods.select(&:trip?).reject { it == @period }
    def homes = @periods.select(&:home?).sort_by { it.starts_at || Time.at(0) }
    def home_row = homes.last

    def date(key) = (Date.iso8601(@values[key]) rescue nil)
    def minute(key)
      return START_OF_DAY if @values[key].blank?

      @values[key].to_i.clamp(0, Clock::DAY - Clock::GRID)
    end

    def local(zone, day, minute) = zone.parse(day.iso8601) + (minute || 0).minutes

    # A trip's dates as the person entered them: the arrival in the trip's
    # zone, the return in the home zone.
    def dates_of(row)
      [ row.starts_at.in_time_zone(row.zone).to_date,
        row.ends_at.in_time_zone(home_at(row.ends_at)).to_date ]
    end

    def home_at(time) = (homes.reverse.find { it.starts_at.nil? || it.starts_at <= time } || home_row)&.zone || home_zone

    # [problem, summary] per the design: a problem wins, and there is no
    # summary until everything it needs is answered.
    def judge
      @judge ||= case kind
      when "trip" then judge_trip
      when "move" then judge_move
      else [ nil, nil ]
      end
    end

    def judge_trip
      return [ t("problem_home"), nil ] if @zone == home_zone && !edit?

      from, to = date("a"), date("b")
      return [ nil, nil ] if from.nil? || to.nil?
      return [ t("problem_order"), nil ] if to < from

      clash = trips.find { dates_of(it).then { |a, b| from < b && to > a } }
      if clash
        a, b = dates_of(clash)
        return [ t("problem_overlap", city: clash.city, dates: Words.range(a, b, today: @today)), nil ]
      end
      # Same day with times that cross over, read in two zones.
      return [ t("problem_order"), nil ] if ends_at <= starts_at

      whence = if from == to
        t("summary_trip_on", date: Words.date(from, today: @today))
      else
        head, tail = Words.range(from, to, today: @today).split(/ – |–/, 2)
        t("summary_trip_from", from: head, to: tail)
      end
      [ nil, t("summary_trip", when: whence, city: city, home: home) ]
    end

    def judge_move
      return [ t("problem_same_move", home: home), nil ] if @zone == home_zone

      day = date("a")
      return [ nil, nil ] if day.nil?

      last = homes.last
      if last&.starts_at && day <= (moved = last.starts_at.in_time_zone(last.zone).to_date)
        return [ t("problem_before_move", date: Words.date(moved, today: @today)), nil ]
      end

      text = t("summary_move", date: Words.date(day, today: @today), city: city, home: home)
      text += t("summary_move_trip", city: trip_during_move.city) if trip_during_move
      [ nil, text ]
    end

    # One date question: the quick days, Pick a date, the month when it is
    # open, and "Around what time?" once there is a date.
    def field(key, question, min: nil)
      day = date(key)
      calendar_key = "cal_#{key}"
      open = @values[calendar_key].present?
      quick = quick_days(key, min)
      picked = day && quick.none? { |_, quick_day| quick_day == day }
      chips = quick.map do |name, quick_day|
        Chip.new(label: t(name), on: day == quick_day && !open,
                 params: params_with(key => quick_day.iso8601, calendar_key => nil))
      end
      chips << Chip.new(label: picked ? Words.date(day, today: @today) : t("pick"), on: open || picked,
                        params: params_with(calendar_key => open ? nil : (day || @today).strftime("%Y-%m")))
      Field.new(key: key, question: question, date: day, chips: chips,
                calendar: open ? calendar(key, month(calendar_key), min) : nil,
                time: chosen_time(key), times: times)
    end

    # The days a chip can say. An arrival or a move is today or yesterday; a
    # return is today or tomorrow, and only a day after the arrival, so that no
    # chip leads to "The day you're back is before the day you arrived". The
    # calendar still takes any day the arrival allows.
    def quick_days(key, min)
      days = key == "b" ? [ [ "today", @today ], [ "tomorrow", @today + 1 ] ] : [ [ "today", @today ], [ "yesterday", @today - 1 ] ]
      min ? days.select { |_, day| day > min } : days
    end

    # The half-hour list, with the start of the day in its place in it under its
    # own name. It is the empty value, so choosing it and choosing nothing are
    # one answer, and the box says it in either case.
    def times
      (0...Clock::DAY).step(Clock::GRID).map do |at|
        at == START_OF_DAY ? [ t("start_of_day", time: Clock.time(at)), "" ] : [ Clock.time(at), at.to_s ]
      end
    end

    def chosen_time(key)
      value = @values[key == "a" ? "at" : "bt"]
      value.present? && value.to_i != START_OF_DAY ? value.to_s : ""
    end

    def month(key) = (Date.strptime(@values[key], "%Y-%m") rescue @today.beginning_of_month)

    def calendar(key, first, min)
      lead = (first.wday + 6) % 7
      cells = Array.new(lead) { nil } + (first..first.end_of_month).map do |day|
        Cell.new(label: day.day.to_s, date: day, on: day == date(key), today: day == @today,
                 off: min.present? && day < min, params: params_with(key => day.iso8601, "cal_#{key}" => nil))
      end
      Calendar.new(label: I18n.l(first, format: "%B %Y"),
                   previous: params_with("cal_#{key}" => first.prev_month.strftime("%Y-%m")),
                   following: params_with("cal_#{key}" => first.next_month.strftime("%Y-%m")),
                   cells: cells)
    end
  end
end
