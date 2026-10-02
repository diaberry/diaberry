# A bounded run of days. Every multi-day screen is driven by one of these
# (SPEC §4.4, §8.0). Windows are capped at 92 days so no screen can ever ask
# the database for an unbounded range.
class Window
  MAX_DAYS = 92
  LENGTHS  = [ 14, 30, 90 ].freeze
  DEFAULT_LENGTH = 14

  LENGTH_LABELS = { 14 => "Last 2 weeks", 30 => "Last month", 90 => "Last 3 months" }.freeze
  LENGTH_NAMES  = { 14 => "2 weeks", 30 => "1 month", 90 => "3 months" }.freeze

  MONTHS = %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec].freeze

  attr_reader :start_date, :end_date, :days

  # The length a screen falls back to when the URL names none. Patterns passes
  # the stretch since the person last looked (SPEC §8.4.4); everything else
  # takes the fortnight.
  def self.from_params(params, today:, default_length: DEFAULT_LENGTH)
    length = params[:length].presence&.to_i
    length = default_length unless LENGTHS.include?(length)
    length = DEFAULT_LENGTH unless LENGTHS.include?(length)
    start  = parse_date(params[:start])

    if start
      start = today - (length - 1) if start > today
      new(start_date: start, days: length, today: today)
    else
      new(end_date: today, days: length, today: today)
    end
  end

  # The offered length nearest a span of days, ties to the shorter, never under
  # a fortnight. Nobody comes back after five days wanting five days of chart,
  # and a period that keeps changing size is a period nobody can compare
  # against (SPEC §8.4.4).
  def self.nearest_length(span)
    return DEFAULT_LENGTH if span.nil? || span < DEFAULT_LENGTH
    LENGTHS.min_by { [ (span - it).abs, it ] }
  end

  def self.single_day(date, today:)
    new(start_date: date, days: 1, today: today)
  end

  def self.parse_date(value)
    Date.iso8601(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  def initialize(start_date: nil, end_date: nil, days: DEFAULT_LENGTH, today: Current.today)
    @days  = days.clamp(1, MAX_DAYS)
    @today = today
    if start_date
      @start_date = start_date
      @end_date   = [ start_date + (@days - 1), today ].min
    else
      @end_date   = end_date || today
      @start_date = @end_date - (@days - 1)
    end
  end

  def today = @today
  def dates = (start_date..end_date)
  def to_a  = dates.to_a
  def length = (end_date - start_date).to_i + 1

  # True when the window runs up to today — the label and the "Today" pill
  # both key off this.
  def current? = end_date >= @today

  def include_today? = dates.cover?(@today)

  # The same number of days immediately before this window.
  def previous
    Window.new(end_date: start_date - 1, days: @days, today: @today)
  end
  alias previous_page previous

  # nil at today: there is no page forward from the present.
  def next_page
    return nil if current?
    Window.new(start_date: end_date + 1, days: @days, today: @today)
  end

  def label
    return LENGTH_LABELS[@days] || "Last #{@days} days" if current? && aligned_to_today?
    span_label
  end

  # "4 – 17 Aug" within one month, "4 Aug – 17 Aug" across two, with the year
  # appended when it is not the current one: "4 – 17 Aug, 2025", or after
  # `before_year` when a comma would meet another ("4 – 17 Aug 2025, made …").
  def span_label(before_year: ", ")
    suffix = end_date.year == @today.year ? "" : "#{before_year}#{end_date.year}"
    if start_date.month == end_date.month && start_date.year == end_date.year
      "#{start_date.day} – #{end_date.day} #{MONTHS[end_date.month - 1]}#{suffix}"
    else
      "#{start_date.day} #{MONTHS[start_date.month - 1]} – " \
        "#{end_date.day} #{MONTHS[end_date.month - 1]}#{suffix}"
    end
  end

  # "the 2 weeks before" — used by insight copy and delta chips.
  def period_word
    case length
    when 1 then "day"
    when 7 then "week"
    when 14 then "2 weeks"
    when 28..31 then "month"
    when 88..92 then "3 months"
    else "#{length} days"
    end
  end

  def comparison_label = "the #{period_word} before"

  def length_name = LENGTH_NAMES[@days] || "#{@days} days"

  # The key is always present, and its value is nil for a window that runs up
  # to today: `default_url_options` carries the *current* window's params onto
  # every link (ApplicationController), so a link to a window ending today has
  # to say `start: nil` out loud or it inherits the start it is stepping away
  # from and points back at the page it is on. Never `.compact` these before
  # handing them to `url_for`.
  def to_params
    { length: @days, start: (start_date.iso8601 unless current? && aligned_to_today?) }
  end

  def ==(other)
    other.is_a?(Window) && other.start_date == start_date && other.end_date == end_date
  end
  alias eql? ==

  def hash = [ start_date, end_date ].hash

  private

  # A window "ending today" is one whose last day is today and whose length
  # has not been truncated.
  def aligned_to_today? = end_date == @today && length == @days
end
