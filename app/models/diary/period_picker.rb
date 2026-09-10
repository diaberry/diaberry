module Diary
  # The period dialog (SPEC §8.2.1). It carries a draft: the length chips and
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
    # the design's Save behaves — otherwise it keeps its own first day.
    def draft_window
      @draft_window ||=
        if draft_ends_today?
          Window.new(end_date: @today, days: draft_length, today: @today)
        else
          Window.new(start_date: draft_start, days: draft_length, today: @today)
        end
    end

    # What the calendar lights: the window **Save would build**, not the draft's
    # own two ends. Those are not the same once the draft reaches today, and the
    # difference was visible and wrong — pressing "1 month" over a fortnight
    # left the fortnight lit while Save quietly meant the last thirty days, so
    # the reader concluded they had to go and tap a first day (user report: "when I
    # press 1 month why there are still 2 weeks selected... this would save the
    # user 1 click"). Measured before the fix: the chip, the preview and Save
    # all said a month, and the calendar was sixteen days short.
    def draft_range = @draft_range ||= draft_window.start_date..draft_window.end_date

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

    # Which month the dialog opens on, before anything is picked: the one the
    # window **ends** in. It used to be the month the window began in, so a
    # fortnight straddling the turn of a month opened on the old one with today
    # nowhere on the sheet, and a three-month window opened three months back
    # (user report: "its september and the calendar picker shows august"). Not
    # `@today` either — a window over last June should open on June, not on
    # now. Only the first render consults this: from then on the month is in
    # the URL as `cal`.
    def anchor_date = draft_end

    def state_for(date)
      classes = []
      classes << "is-today" if date == @today
      if date == draft_range.first || date == draft_range.last
        classes << "is-edge"
      elsif draft_range.cover?(date)
        classes << "in-draft"
      end
      classes.join(" ")
    end

    def full_date(date) = "#{date.day} #{Window::MONTHS[date.month - 1]}"
  end
end
