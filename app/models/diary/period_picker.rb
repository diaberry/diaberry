module Diary
  # The period dialog (PLAN §8.2.1). It carries a draft: the length chips and
  # the mini-calendar change the draft, Save turns the draft into the window.
  class PeriodPicker
    MONTH_NAMES = %w[January February March April May June July August September October November December].freeze
    MINI_HEADINGS = %w[Mo Tu We Th Fr Sa Su].freeze
    YEARS_BACK = 6

    Cell = Struct.new(:date, :label, :state, :future, keyword_init: true) do
      def blank? = date.nil?
      def future? = !!future
    end

    attr_reader :today

    def initialize(window, params:, today:)
      @window = window
      @params = params
      @today = today
    end

    def open? = @params[:period].present?

    def draft_length
      length = @params[:draft_length].presence&.to_i
      Window::LENGTHS.include?(length) ? length : @window.days
    end

    def draft_start
      Window.parse_date(@params[:draft_start]) || @window.start_date
    end

    def draft_end = [ draft_start + (draft_length - 1), @today ].min

    # A draft that reaches today becomes a plain "last N days" window, the way
    # the prototype's Save behaves — otherwise it keeps its own first day.
    def draft_window
      if draft_ends_today?
        Window.new(end_date: @today, days: draft_length, today: @today)
      else
        Window.new(start_date: draft_start, days: draft_length, today: @today)
      end
    end

    def draft_ends_today? = draft_end >= @today

    # "Last 2 weeks" when it runs up to today, otherwise "4 Aug – 17 Aug".
    def preview_label
      return Window::LENGTH_LABELS[draft_length] || "Last #{draft_length} days" if draft_ends_today?
      "#{full_date(draft_start)} – #{full_date(draft_end)}"
    end

    def preview_note = draft_ends_today? ? "up to today" : nil

    def calendar_month
      parsed = @params[:cal].presence
      if parsed && parsed.match?(/\A\d{4}-\d{2}\z/)
        year, month = parsed.split("-").map(&:to_i)
        Date.new(year, month, 1)
      else
        Date.new(draft_start.year, draft_start.month, 1)
      end
    rescue Date::Error
      Date.new(draft_start.year, draft_start.month, 1)
    end

    def month_label = MONTH_NAMES[calendar_month.month - 1]
    def year_label = calendar_month.year.to_s
    def previous_month = calendar_month - 1.month
    def next_month = calendar_month + 1.month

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

    # Mon-first grid for the month on show; clicking a day picks the window's
    # first day, and future days are out of reach.
    def cells
      first = calendar_month
      leading = (first.wday + 6) % 7
      blanks = Array.new(leading) { Cell.new(date: nil, label: "", state: "is-blank") }
      days = (first..first.end_of_month).map do |date|
        Cell.new(date: date, label: date.day.to_s, state: state_for(date), future: date > @today)
      end
      blanks + days
    end

    def length_options
      Window::LENGTHS.map do |length|
        { length: length, label: Window::LENGTH_NAMES[length], current: length == draft_length }
      end
    end

    def title = "Which period?"
    def hint = "Tap the first day of the period you want to see"

    private

    def state_for(date)
      classes = []
      classes << "is-today" if date == @today
      if date == draft_start || date == draft_end
        classes << "is-edge"
      elsif date.between?(draft_start, draft_end)
        classes << "in-draft"
      end
      classes.join(" ")
    end

    def full_date(date) = "#{date.day} #{Window::MONTHS[date.month - 1]}"
  end
end
