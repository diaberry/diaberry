module Charts
  # The fourth daily chart: insulin and carbs still on board across the day
  # (SPEC §8.3.4). Geometry only — the decay models live in Insulin::OnBoard
  # and Carbs::OnBoard.
  #
  # Two series on one plot with two different units, so each is scaled to its
  # own ceiling. That is a liberty a chart usually should not take, and it is
  # the right one here: the question the lane answers is *when* insulin and
  # carbs overlap, not how many units one gram is worth. Neither axis is
  # labelled, for the same reason — the scrub gives the numbers.
  class OnBoardLane
    HEIGHT = 100
    TOP = 8
    BASELINE = 92
    FULL_HEIGHT = BASELINE - TOP
    # Five minutes is finer than a 954-unit-wide plot can show and keeps the
    # scrub's interpolation honest between samples.
    STEP_MIN = 5
    # Never scale to less than this, or one small dose fills the plot.
    MIN_INSULIN_SCALE = 1.0
    MIN_CARB_SCALE = 10.0
    CARB_SCALE_STEP = 10.0

    attr_reader :carbs

    # `carbs:` is the user's preference, not a question about the data: with it
    # off the lane draws insulin alone and says so in its title.
    def initialize(day, timezone: Current.timezone, treatments: nil, carbs: true)
      @midnight = day.in_time_zone(timezone).beginning_of_day
      @carbs = carbs
      rows = treatments || self.class.treatments_for(day)
      @insulin = Insulin::OnBoard.new(rows, midnight: @midnight)
      @cob = Carbs::OnBoard.new(rows, midnight: @midnight)
    end

    # A dose given at 22:00 is still working at 01:00, so the day before is
    # read too — the same carry-over BasalPath does for temp basals (SPEC §5.7).
    def self.treatments_for(day)
      Treatment.between(day - 1, day).chronological.to_a
    end

    def title = carbs? ? "Insulin & carbs on board" : "Insulin on board"

    def carbs? = @carbs

    def any? = @insulin.any? || (carbs? && @cob.any?)

    def minutes = @minutes ||= (0..DayGeometry::MINUTES).step(STEP_MIN).to_a

    def insulin_series = @insulin_series ||= minutes.map { @insulin.units_at(it) }

    def carb_series = @carb_series ||= minutes.map { @cob.grams_at(it) }

    def insulin_scale
      @insulin_scale ||= [ MIN_INSULIN_SCALE, insulin_series.max.to_f.ceil ].max
    end

    def carb_scale
      @carb_scale ||= [
        MIN_CARB_SCALE, (carb_series.max.to_f / CARB_SCALE_STEP).ceil * CARB_SCALE_STEP
      ].max
    end

    def insulin_path = path(insulin_series, insulin_scale)

    def carb_path = path(carb_series, carb_scale)

    # The tint under the COB line, closed along the baseline.
    def carb_fill_path
      return "" if carb_path.blank?
      "#{carb_path} L #{DayGeometry.x(DayGeometry::MINUTES)} #{BASELINE} " \
        "L #{DayGeometry.x(0)} #{BASELINE} Z"
    end

    def note
      return "nothing on board" unless any?
      parts = [ "peak #{format('%.1f', insulin_series.max)} U" ]
      parts << "#{carb_series.max.round} g" if carbs? && @cob.any?
      parts.join(" · ")
    end

    # [minute, units, grams] on the sampling grid. The scrub interpolates
    # between these rather than snapping, so the readout tracks the pointer.
    def samples
      minutes.each_with_index.map do |minute, index|
        [ minute, insulin_series[index].round(3), carb_series[index].round(2) ]
      end
    end

    private

    def path(series, scale)
      series.each_with_index.map { |value, index|
        y = (BASELINE - (value / scale) * FULL_HEIGHT).round(1)
        "#{index.zero? ? 'M' : 'L'} #{DayGeometry.x(minutes[index])} #{y}"
      }.join(" ")
    end
  end
end
