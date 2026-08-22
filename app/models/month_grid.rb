# The month grid behind both calendar dialogs: the diary's "Which period?" and
# a day's "Pick a day" (SPEC §8.2.1, §8.3). The grid, the month and year menus
# and the month stepper are the same in each; what differs is the anchor day and
# which cells are lit, so those are left to the including class.
module MonthGrid
  MONTH_NAMES = %w[January February March April May June July August September
                   October November December].freeze
  MINI_HEADINGS = %w[Mo Tu We Th Fr Sa Su].freeze
  YEARS_BACK = 6

  Cell = Struct.new(:date, :label, :state, :future, keyword_init: true) do
    def blank? = date.nil?
    def future? = !!future
  end

  def calendar_month
    given = @params[:cal].presence
    return month_of(anchor_date) unless given&.match?(/\A\d{4}-\d{2}\z/)
    year, month = given.split("-").map(&:to_i)
    Date.new(year, month, 1)
  rescue Date::Error
    month_of(anchor_date)
  end

  def month_label = MONTH_NAMES[calendar_month.month - 1]
  def year_label  = calendar_month.year.to_s
  def previous_month = calendar_month - 1.month
  def next_month     = calendar_month + 1.month

  def months
    MONTH_NAMES.each_with_index.map do |name, index|
      { label: name, month: Date.new(calendar_month.year, index + 1, 1),
        current: index + 1 == calendar_month.month }
    end
  end

  def years
    (@today.year - YEARS_BACK..@today.year).to_a.reverse.map do |year|
      { label: year.to_s, month: Date.new(year, calendar_month.month, 1),
        current: year == calendar_month.year }
    end
  end

  # Mon-first, with the days before the 1st left blank. Future days are out of
  # reach: there is nothing recorded there yet.
  def cells
    first = calendar_month
    blanks = Array.new((first.wday + 6) % 7) { Cell.new(date: nil, label: "", state: "is-blank") }
    days = (first..first.end_of_month).map do |date|
      Cell.new(date: date, label: date.day.to_s, state: state_for(date), future: date > @today)
    end
    blanks + days
  end

  private

  def month_of(date) = Date.new(date.year, date.month, 1)
end
