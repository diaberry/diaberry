class DiaryController < ApplicationController
  before_action :load_window

  def show
    @calendar = Diary::Calendar.for(@window)
    @rail = Rail.new(@calendar.aggregate, units: Current.user.units,
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
    @selected = @calendar.selected(selected_date)
    @backfill = Nightscout::Backfill.progress
    @period = Diary::PeriodPicker.new(@window, params: params, today: Current.today)
    @library = Tag.ordered.to_a

    # Data changes at most every twelve hours, so an unchanged diary comes back
    # as a 304 rather than a re-render (PLAN §11.6).
    fresh_when etag: [ @window.to_params, latest_stat_change, DayTag.maximum(:updated_at),
                       Current.user.updated_at, @selected&.date, @period.open?, @backfill ],
               public: false
  end

  private

  def latest_stat_change
    @calendar.day_cells.filter_map { it.stat&.updated_at }.max
  end

  def selected_date = Window.parse_date(params[:selected])

  # The first import is still running and there is nothing to show yet.
  def importing?
    @backfill.present? && @backfill[:state] == "running" && !@calendar.any_data?
  end
  helper_method :importing?
end
