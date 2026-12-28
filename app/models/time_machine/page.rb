module TimeMachine
  # What one response draws (SPEC §8.4.8): one tab, with every year of it, so
  # changing year asks the server nothing, and the days of one month if one is
  # open.
  class Page
    # A history this short is all in colour; a longer one colours one year.
    FRESH_DAYS = 366

    # A month as it is written on a card or a row. `step` and `value` are nil
    # for a month with no data.
    Card = Data.define(:month, :value, :step, :note)
    # One square of an open month. `inside` is false before the history begins
    # and after today.
    Day = Data.define(:date, :value, :step, :inside)
    # What stands in the middle of the snail, and the sentence for the picture.
    Centre = Data.define(:big, :small, :picture)

    # `window` is the last of the three years the snail shows.
    attr_reader :history, :metrics, :metric, :year, :window, :zone, :open

    def initialize(history, carbs:, zone:, metric: nil, year: nil, month: nil, window: nil)
      @history = history
      @zone = zone
      @metrics = Metric.available(history, carbs: carbs)
      @metric = Metric.pick(metric, from: @metrics)
      @open = openable(month)
      @year = open&.year || history.year(year.to_s.to_i)&.number || history.today.year
      @window = showing(window.to_s.to_i) || Charts::Snail.window_for(@year, first: first_day.year, last: today.year)
    end

    def today = history.today
    def day_one? = history.day_one?
    def first_day = history.first_day || today
    def years = history.years

    def scale = @scale ||= Scale.for(history.months, metric)

    def step(month)
      value = metric.value(month.tally)
      scale.step(value) if value
    end

    # A snail for every window.
    def snails
      @snails ||= windows.map { Charts::Snail.new(first_day: first_day, today: today, last_year: it) }
    end

    def group_for(year) = Charts::Snail.group_for(year, first: first_day.year, last: today.year)
    def older(window) = Charts::Snail.older(window, first: first_day.year)
    def newer(window) = Charts::Snail.newer(window, first: first_day.year, last: today.year)

    # Only one year is in colour, unless there is barely more than one, and
    # only one month while a month is open.
    def lit?(year, number)
      return picked?(year, number) if open

      fresh? || year == self.year
    end

    def fresh? = (today - first_day).to_i <= FRESH_DAYS
    def picked?(year, number) = open.present? && open.year == year && open.number == number

    # "2025-03", as a month's address and data attributes spell it.
    def key(month) = month.date.strftime("%Y-%m")

    def days(month)
      history.days(month).map do |date, tally|
        value = tally && metric.value(tally)

        Day.new(date: date, value: value && metric.format(value), step: value && day_scale.step(value), inside: !tally.nil?)
      end
    end

    def day_label(day)
      date = "#{day.date.day} #{Date::MONTHNAMES[day.date.month]} #{day.date.year}"
      return text("day_none", day: date) unless day.value

      text(day.date == today ? "day_label_so_far" : "day_label", day: date, value: day.value, spoken: metric.spoken)
    end

    # "76% so far": a year's number beside its name, on a phone.
    def year_value(year) = year == today.year ? text("value_so_far", value: big(year)) : big(year)

    # "64% in range", under an open month's name on a phone.
    def month_summary(month)
      value = metric.format(metric.value(month.tally))

      text(month.current? ? "month_summary_so_far" : "month_summary", value: value, spoken: metric.spoken)
    end

    # What the button under a month says once a phone has picked a day.
    def day_action(day) = text("open_day", day: "#{day.date.day} #{Window::MONTHS[day.date.month - 1]}", value: day.value)

    # "12 Mar 2025"
    def day_name(date) = "#{date.day} #{Window::MONTHS[date.month - 1]} #{date.year}"

    def centre = open ? month_centre(open) : year_centre(year)

    def year_centre(year)
      Centre.new(big: big(year), small: small(year), picture: picture(year.to_s, big(year)))
    end

    def month_centre(month)
      value = metric.value(month.tally)
      big = value ? metric.format(value) : text("no_data")
      short = "#{Window::MONTHS[month.number - 1]} #{month.year}"

      Centre.new(big: big, small: daily? ? text("a_day", period: short) : short,
                 picture: picture("#{Date::MONTHNAMES[month.number]} #{month.year}", big))
    end

    # The month of a piece of the snail; nil where history has none.
    def month(year, number) = history.month(year, number)

    # The year's number, as it stands in the middle of the snail.
    def big(year)
      value = history.year(year) && metric.value(history.year(year).tally)
      value ? metric.format(value) : text("no_data")
    end

    # What the number in the middle is of: "2026 so far", "a day, 2025".
    def small(year)
      period = year == today.year ? text("year_so_far", year: year) : year.to_s
      daily? ? text("a_day", period: period) : period
    end

    def daily? = %w[insulin carbs].include?(metric.key)

    # Left, top, right and bottom.
    def season_names = Seasons.sides(zone).map { text("seasons.#{it}") }

    def card(month)
      value = metric.value(month.tally)

      Card.new(month: month, value: value && metric.format(value), step: step(month), note: value && note(month))
    end

    def month_label(card)
      name = "#{Date::MONTHNAMES[card.month.number]} #{card.month.year}"
      return text("month_without", month: name) unless card.value

      [ text("open_month", month: name, value: card.value, spoken: metric.spoken), card.note ].compact.join(", ")
    end

    private

    def windows = Charts::Snail.windows(first: first_day.year, last: today.year)

    # The window that was asked for, if there is one and it has the year in it.
    def showing(asked) = (asked if windows.include?(asked) && year.between?(asked - 2, asked))

    # A month with a number to open; anything else asked for is no month.
    def openable(asked)
      found = asked.to_s.match(/\A(\d{4})-(\d{2})\z/) or return
      month = history.month(found[1].to_i, found[2].to_i)
      month if month && metric.value(month.tally)
    end

    def day_scale = @day_scale ||= scale.for_days

    # The picture in one sentence, for somebody who cannot see it.
    def picture(period, value) = text("picture", metric: metric.label, period: period, value: value)

    # A thin month says how thin; a whole one only says if it is not whole yet.
    def note(month)
      if metric.thin?(month.tally)
        text("days", count: metric.days(month.tally))
      elsif month.starts_late?
        text("from", date: "#{month.from.day} #{Window::MONTHS[month.from.month - 1]}")
      elsif month.current?
        text("so_far")
      end
    end

    def text(key, **values) = I18n.t("patterns.time_machine.#{key}", **values)
  end
end
