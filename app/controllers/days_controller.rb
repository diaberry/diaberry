class DaysController < ApplicationController
  before_action :load_window
  before_action :load_day

  # Reads raw readings, treatments and the basal series for this one day only
  # (SPEC §8.3) — the only screen that touches the readings table for a day.
  def show
    readings = GlucoseReading.on(@date).chronological.to_a
    treatments = Treatment.on(@date).chronological.to_a
    units = Current.user.units

    @trace = Charts::DayTrace.new(readings, low: Current.user.low_mgdl,
                                  high: Current.user.high_mgdl, units: units)
    @bolus = Charts::BolusBars.new(treatments)
    @basal = Charts::BasalPath.new(@date, temp_basals: treatments.select { it.kind == "temp_basal" })
    # This one reads yesterday too: a dose given at 22:00 is still working at
    # 01:00. Still a single day's worth of rows, so it stays inside §11's rule
    # against multi-day raw reads.
    @onboard = Charts::OnBoardLane.new(@date, carbs: Current.user.counts_carbs?)
    @rail = Rail.new(Glucose::Aggregate.new([ @stat ].compact, days: 1), units: units,
                     insulin_label: "Insulin that day",
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
    @tags = DayTag.names_by_day(@date..@date)[@date] || []
    @library = Tag.ordered.to_a
    @picker = Days::DayPicker.new(@date, params: params, today: Current.today)

    # The picker's state is in the query string, so it belongs in the etag —
    # otherwise opening the dialog can be answered with the page without it.
    # The carbs preference can be derived rather than stored, so a sync that
    # brings in the first meal changes the rail without touching the user row.
    fresh_when etag: [ @date, @stat&.updated_at, DayTag.maximum(:updated_at),
                       Current.user.updated_at, Current.user.counts_carbs?,
                       readings.length, install_banner_state,
                       params[:pick], params[:cal] ], public: false
  end

  private

  def load_day
    @date = Window.parse_date(params[:date])
    raise ActionController::RoutingError, "Not Found" if @date.nil?
    @stat = DayStat.find_by(day: @date)
  end

  # ‹ › in the header step a day at a time, never into the future.
  def previous_day = @date - 1
  def next_day = @date < Current.today ? @date + 1 : nil
  helper_method :previous_day, :next_day
end
