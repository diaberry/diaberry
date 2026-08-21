class DaysController < ApplicationController
  before_action :load_window
  before_action :load_day

  def show
    @rail = Rail.new(Glucose::Aggregate.new([ @stat ].compact, days: 1),
                     units: Current.user.units, insulin_label: "Insulin that day",
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
    @tags = DayTag.names_by_day(@date..@date)[@date] || []
  end

  private

  def load_day
    @date = Window.parse_date(params[:date])
    raise ActionController::RoutingError, "Not Found" if @date.nil?
    @stat = DayStat.find_by(day: @date)
  end
end
