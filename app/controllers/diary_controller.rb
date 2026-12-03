class DiaryController < ApplicationController
  before_action :load_window
  before_action :load_period

  def show
    @calendar = Diary::Calendar.for(@window)
    @rail = Rail.new(@calendar.aggregate, units: Current.user.units,
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
    @selected = @calendar.selected(selected_date)
    @backfill = Nightscout::Backfill.progress
    @library = Tag.ordered.to_a
    # Only for a window that came back empty: it asks the aggregate table where
    # the history begins and ends, and nothing else needs the answer.
    @empty = Diary::EmptyState.for(@window) unless @calendar.any_data?

    # The diary revalidates itself every 60 seconds while it is open (SPEC
    # §8.2), and this key is what that costs: a poll changes at most one day's
    # worth of rows, so a tick that lands on an unchanged diary comes back as a
    # 304 rather than a re-render (SPEC §11.6). Never put a clock in here.
    fresh_when etag: [ @window.to_params, cache_stamp(latest_stat_change),
                       cache_stamp(DayTag.maximum(:updated_at)),
                       cache_stamp(Current.user.updated_at), Current.user.counts_carbs?,
                       @selected&.date, @period.open?, @backfill,
                       install_banner_state, tour_state, Current.loop_light.etag,
                       # The back arrow greys against the first day there is,
                       # and the empty panel names it. A sidecar import walks
                       # that date backwards behind the page (SPEC §5.4).
                       Current.history.cache_key, @empty&.cache_key,
                       # An answer landing overnight changes the line above the
                       # card and nothing else in this key (SPEC §11.6).
                       Experiment.unseen.count ],
               public: false
  end

  private

  def latest_stat_change
    @calendar.day_cells.filter_map { it.stat&.updated_at }.max
  end

  def selected_date = Window.parse_date(params[:selected])

  # The first import is still running, or waiting to try again, and there is
  # nothing to show yet.
  def importing?
    @backfill.present? && @backfill[:state].in?(%w[running waiting]) && !@calendar.any_data?
  end
  helper_method :importing?
end
