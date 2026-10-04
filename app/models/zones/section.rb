module Zones
  # Profile's "My time zone" (SPEC §8.8), everything the page shows:
  # the home row with its live clock, the trips running now and planned, and
  # the history behind the clock-arrow button. Read from `zone_periods`, a
  # handful of rows.
  class Section
    # One trip in the list. `edit_params` open the window at its dates.
    Trip = Data.define(:period, :group, :title, :offset, :detail, :edit_params)

    # One line of the history: a past trip, or a move.
    Moment = Data.define(:period, :kind, :date, :year, :text, :out, :removable, :remove_title,
                         :confirm_text, :confirm_label, :edit_params)

    Hands = Data.define(:hour_deg, :minute_deg)

    def initialize(user: Current.user, today: Current.today, now: Time.current)
      @user = user
      @today = today
      @now = now
      @periods = ZonePeriod.all.to_a
    end

    def home_zone = @user.timezone
    def home = homes.last&.city || ZonePeriod.city_for(home_zone)

    # "Home · 14:05" while a trip is running, "Your time zone · 14:05" when not.
    def home_line
      label = current ? t("home") : t("yours")
      "#{label} · #{Words.now_in(home_zone, at: @now)}"
    end

    # The home clock's hands, as they stood when the page was drawn.
    def hands
      local = @now.in_time_zone(home_zone)
      minutes = local.hour * 60 + local.min
      Hands.new(hour_deg: ((minutes % 720) / 2.0).round(1), minute_deg: (local.min * 6.0).round(1))
    end

    def trips
      listed = []
      if current
        from, to = dates_of(current)
        rel = relative(current.zone)
        listed << row(current, t("active"), t("now_there", time: Words.now_in(current.zone, at: @now), relative: rel,
                                                            home: home, date: Words.date(to, today: @today).sub(/ \d{4}\z/, "")))
      end
      planned.each_with_index do |trip, index|
        listed << row(trip, (t("planned") if index.zero?), days_text(trip))
      end
      listed
    end

    def history
      items = past.map { [ dates_of(it).first, it ] } +
              moves.map { [ it.starts_at.in_time_zone(it.zone).to_date, it ] }
      latest_move = moves.last
      items.sort_by { |date, _| date }.reverse.map do |date, period|
        period.trip? ? past_trip(date, period) : move(date, period, latest: period == latest_move)
      end
    end

    def history? = history.any?

    private

    def t(key, **vars) = I18n.t("zones.profile.#{key}", **vars)

    def trips_all = @periods.select(&:trip?)
    def homes = @periods.select(&:home?).sort_by { it.starts_at || Time.at(0) }
    def moves = homes.drop(1)

    # Where a trip stands is a moment, not a date: from the arrival to the
    # return. `@today` is the date on the clock the person is on, the return
    # date is a home date, and comparing them turned a trip over hours before it
    # began or ended, and never let a trip inside one day run at all.
    def current = @current ||= trips_all.find { it.starts_at <= @now && it.ends_at > @now }
    def planned = trips_all.select { it.starts_at > @now }.sort_by(&:starts_at).reverse
    def past = trips_all.select { it.ends_at <= @now }

    def dates_of(trip)
      @dates ||= {}
      @dates[trip.id] ||= [ trip.starts_at.in_time_zone(trip.zone).to_date,
                            trip.ends_at.in_time_zone(home_at(trip.ends_at)).to_date ]
    end

    def home_at(time) = (homes.reverse.find { it.starts_at.nil? || it.starts_at <= time } || homes.last)&.zone || home_zone

    def row(trip, group, detail)
      from, to = dates_of(trip)
      Trip.new(period: trip, group: group, title: t("trip_title", city: trip.city, dates: Words.range(from, to, today: @today)),
               offset: Words.delta(trip.zone, home_zone, at: @now), detail: detail, edit_params: edit_params(trip))
    end

    def days_text(trip)
      from, to = dates_of(trip)
      count = (to - from).to_i
      count <= 0 ? t("part_of_a_day", city: trip.city) : t("days", count: count, city: trip.city)
    end

    # ", tomorrow" when the clock there is already on tomorrow.
    def relative(zone)
      there = @now.in_time_zone(zone).to_date
      here = @now.in_time_zone(home_zone).to_date
      return t("tomorrow") if there > here
      return t("yesterday") if there < here
      ""
    end

    def edit_params(trip)
      from, to = dates_of(trip)
      # A trip saved before the start of the day was nine in the morning has no
      # minute, and was resolved at midnight: it reopens as it was.
      { tz: { "mode" => "edit", "id" => trip.id.to_s, "a" => from.iso8601, "at" => (trip.start_minute || 0).to_s,
              "b" => to.iso8601, "bt" => (trip.end_minute || 0).to_s }.compact_blank }
    end

    def past_trip(date, trip)
      from, to = dates_of(trip)
      Moment.new(period: trip, kind: :trip, date: Words.date(date, today: date), year: (date.year if date.year != @today.year),
                 text: trip.city, out: "#{Words.range(from, to, today: @today)} · #{Words.delta(trip.zone, home_zone, at: @now)}",
                 removable: true, remove_title: t("remove_title"),
                 confirm_text: t("history_remove_confirm", home: home), confirm_label: t("remove"),
                 edit_params: edit_params(trip))
    end

    # "Moved to Oslo, from London". Only the latest move can be undone.
    def move(date, home_row, latest:)
      before = homes[homes.index(home_row) - 1]
      Moment.new(period: home_row, kind: :move, date: Words.date(date, today: date), year: (date.year if date.year != @today.year),
                 text: t("moved_to", city: home_row.city), out: t("moved_from", city: before.city),
                 removable: latest, remove_title: t("undo_title"),
                 confirm_text: t("undo_confirm", city: before.city), confirm_label: t("undo"), edit_params: nil)
    end
  end
end
