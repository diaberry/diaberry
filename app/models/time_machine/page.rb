module TimeMachine
  # What one response draws (SPEC §8.4.8): one tab, with every year of it, so
  # changing year asks the server nothing.
  class Page
    # A history this short is all in colour; a longer one colours one year.
    FRESH_DAYS = 366

    # A month as it is written on a card or a row. `step` and `value` are nil
    # for a month with no data.
    Card = Data.define(:month, :value, :step, :note)

    attr_reader :history, :metrics, :metric, :year, :zone

    def initialize(history, carbs:, zone:, metric: nil, year: nil)
      @history = history
      @zone = zone
      @metrics = Metric.available(history, carbs: carbs)
      @metric = Metric.pick(metric, from: @metrics)
      @year = history.year(year.to_s.to_i)&.number || history.today.year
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

    # The snail for each group of years, and which of them holds `year`.
    def snails
      @snails ||= Charts::Snail.groups(first: first_day.year, last: today.year).map do |last_year|
        Charts::Snail.new(first_day: first_day, today: today, last_year: last_year)
      end
    end

    def group_for(year) = Charts::Snail.group_for(year, first: first_day.year, last: today.year)

    # Only one year is in colour, unless there is barely more than one.
    def lit?(year) = year == self.year || (today - first_day).to_i <= FRESH_DAYS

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

    # The picture in one sentence, for somebody who cannot see it.
    def picture(year)
      text("picture", metric: metric.label, year: year, value: big(year))
    end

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
