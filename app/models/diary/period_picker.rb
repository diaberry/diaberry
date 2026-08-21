module Diary
  # The period dialog (PLAN §8.2.1). It carries a draft: the length chips and
  # the mini-calendar change the draft, Save turns the draft into the window.
  class PeriodPicker
    include MonthGrid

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

    def length_options
      Window::LENGTHS.map do |length|
        { length: length, label: Window::LENGTH_NAMES[length], current: length == draft_length }
      end
    end

    def title = "Which period?"
    def hint = "Tap the first day of the period you want to see"

    private

    def anchor_date = draft_start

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
