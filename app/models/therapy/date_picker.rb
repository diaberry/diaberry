module Therapy
  # "It was earlier" — the app's own month calendar, never the browser's date
  # input (SPEC §8.11.3).
  #
  # The same `MonthGrid` the diary's period dialog and the daily view's day
  # picker are built on, so a month reads the same everywhere in Diaberry.
  # Future days are out of reach: a setting cannot have been changed tomorrow.
  class DatePicker
    include MonthGrid

    attr_reader :today, :chosen

    # `anchor:` is the month to open on when nothing has been picked yet — the
    # day a timeline entry already sits on, rather than this month.
    def initialize(params:, today: Current.today, anchor: nil)
      @params = params
      @today = today
      @anchor = anchor
      @chosen = parse(params[:on])
    end

    # The day a save would be filed under. Today unless the user said
    # otherwise, which is the case that needs no control at all — it is stated
    # as text and only becomes a calendar when the answer is no.
    def date = chosen || today

    def backdated? = chosen.present? && chosen != today

    # "14 August 2026", the way the date line names a day it is sure about.
    def label(date = self.date) = I18n.l(date, format: "%-d %B %Y")

    private

    def anchor_date = chosen || @anchor || today

    def state_for(date)
      classes = []
      classes << "is-today" if date == today
      classes << "is-edge" if date == chosen
      classes.join(" ")
    end

    def parse(value)
      return nil if value.blank?
      Date.iso8601(value.to_s)
    rescue Date::Error
      nil
    end
  end
end
