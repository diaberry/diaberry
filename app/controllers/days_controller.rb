class DaysController < ApplicationController
  before_action :load_window
  before_action :load_day

  # Reads raw readings, treatments and the basal series for this one day only
  # (SPEC §8.3) — the only screen that touches the readings table for a day.
  def show
    readings = GlucoseReading.on(@date).chronological.to_a
    treatments = Treatment.on(@date).chronological.to_a
    units = Current.user.units

    # The date as the clock made it (SPEC §4.4, §8.3): 23 or 25 hours when the
    # clocks change, anything around a flight, and none at all on a date the
    # clock jumped over. Every chart below draws across its real length.
    @day = Current.zones.day(@date)

    # Today ends at now: the charts are drawn across a whole day, and the part
    # of it that has not happened yet is not data (SPEC §8.3).
    @marker = Charts::NowMarker.new(@date, day: @day)

    @bolus = Charts::BolusBars.new(treatments, day: @day)
    @basal = Charts::BasalPath.new(@date, temp_basals: treatments.select { it.kind == "temp_basal" },
                                   real_length: true)
    # What the loop said was on board, its own numbers (SPEC §5.8). Reads the
    # tail of yesterday too, so the 00:00 grid point has a neighbour. Still a
    # single day's worth of rows on one index, so it stays inside §11's rule
    # against multi-day raw reads.
    @onboard = Charts::OnBoardLane.new(@date, carbs: Current.user.counts_carbs?, marker: @marker)
    # When the loop was told to behave differently (SPEC §8.3.5). Reads
    # yesterday too, for the runs that cross midnight, plus one indexed lookup
    # for a standing adjustment — the same shape of bounded read as the lane
    # above it, so §11's rule holds.
    @adjust = Charts::AdjustmentLane.new(@date, units: units, marker: @marker)
    @trace = Charts::DayTrace.new(readings, low: Current.user.low_mgdl,
                                  high: Current.user.high_mgdl, units: units, marker: @marker,
                                  day: @day)
    @rail = Rail.new(Glucose::Aggregate.new([ @stat ].compact, days: 1), units: units,
                     insulin_label: "Insulin", carbs_label: "Carbs",
                     low: Current.user.low_mgdl, high: Current.user.high_mgdl)
    # The second drawing of the same numbers, for a phone (SPEC §8.3.7). The page
    # carries both and CSS shows one, so nothing here is a second query.
    @phone = Charts::PhoneDay.new(day: @day, marker: @marker, trace: @trace, onboard: @onboard,
                                  basal: @basal, bolus: @bolus, adjust: @adjust,
                                  average_mgdl: @rail.aggregate.average_mgdl,
                                  stale: Current.loop_light.stale?)
    @tags = DayTag.names_by_day(@date..@date)[@date] || []
    @library = Tag.ordered.to_a
    @picker = Days::DayPicker.new(@date, params: params, today: Current.today)

    # The picker's state is in the query string, so it belongs in the etag —
    # otherwise opening the dialog can be answered with the page without it.
    # The carbs preference can be derived rather than stored, so a sync that
    # brings in the first meal changes the rail without touching the user row.
    # The on-board lane is the same shape of problem: `day_stats` knows nothing
    # about it, so a sync that lands the loop's first samples for this day would
    # otherwise be answered with the version that had no lane. Its etag reuses
    # the rows already loaded and costs no query, and the adjustments lane's
    # etag is there for the same reason: an override landing or being cut short
    # changes nothing else in this key.
    fresh_when etag: [ @date, cache_stamp(@stat&.updated_at),
                       cache_stamp(DayTag.maximum(:updated_at)),
                       cache_stamp(Current.user.updated_at), Current.user.counts_carbs?,
                       readings.length, @onboard.etag, @adjust.etag, install_banner_state, tour_state,
                       Current.loop_light.etag, Experiment.unseen.count,
                       params[:pick], params[:cal], @way_back&.to_params ], public: false
  end

  private

  def load_day
    @date = Window.parse_date(params[:date])
    raise ActionController::RoutingError, "Not Found" if @date.nil?
    @stat = DayStat.find_by(day: @date)
    @way_back = TimeMachine::WayBack.from(params)
  end

  # ‹ › in the header step a day at a time, never into the future.
  def previous_day = @date - 1
  def next_day = @date < Current.today ? @date + 1 : nil
  helper_method :previous_day, :next_day
end
