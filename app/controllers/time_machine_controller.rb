# Every year and month there is (SPEC §8.4.8): the last section of Patterns,
# in a frame of its own. It loads no window on purpose: the period control, the
# hidden tags and the weekday chips never reach it.
class TimeMachineController < ApplicationController
  # Above the filters, so that what they build is put away as well.
  include ReleasesWorkingData

  before_action :only_as_a_frame

  def show
    history = TimeMachine::History.new
    carbs = Current.user.counts_carbs?

    return unless stale?(etag: [ history.stamp, history.today, params[:metric].to_s, params[:year].to_s,
                                 params[:month].to_s, params[:to].to_s, cache_stamp(Current.user.updated_at), carbs,
                                 Current.user.timezone ],
                         public: false)

    @page = page(history, carbs)
  end

  # One month's days, fetched when a month is opened.
  def month
    history = TimeMachine::History.new
    carbs = Current.user.counts_carbs?

    return unless stale?(etag: [ history.stamp, history.today, params[:metric].to_s, params[:month],
                                 cache_stamp(Current.user.updated_at), carbs ],
                         public: false,
                         # It renders no template of its own name, so the one its
                         # markup is in is named: a new version is a new page.
                         template: "time_machine/_month_frame")

    @page = page(history, carbs)
    # A page with no frame in it, so the one asking says it did not load.
    render html: t("patterns.time_machine.no_data"), status: :not_found unless @page.open
  end

  private

  def page(history, carbs)
    TimeMachine::Page.new(history, carbs: carbs, zone: Current.user.timezone,
                          metric: params[:metric], year: params[:year], month: params[:month], window: params[:to])
  end

  # Its address is a piece of Patterns, so asking for it outright goes there.
  def only_as_a_frame
    redirect_to patterns_path(anchor: "time-machine") unless turbo_frame_request?
  end
end
