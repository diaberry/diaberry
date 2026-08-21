module Days
  # "Pick a day" — the diary's calendar dialog with the period parts taken out.
  # There is no draft and no Save: tapping a day goes straight to it, which is
  # what the prototype's daily view does.
  class DayPicker
    include MonthGrid

    attr_reader :today, :date

    def initialize(date, params:, today:)
      @date = date
      @params = params
      @today = today
    end

    def open? = @params[:pick].present?

    def title = "Pick a day"
    def hint  = "Tap a day"

    private

    def anchor_date = @date

    def state_for(date)
      classes = []
      classes << "is-today" if date == @today
      classes << "is-edge" if date == @date
      classes.join(" ")
    end
  end
end
