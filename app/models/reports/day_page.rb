module Reports
  # One day in the "Day by day" section: its numbers beside the three charts
  # the daily view draws (SPEC §8.7.9).
  class DayPage
    def initialize(stat, document)
      @stat = stat
      @document = document
    end

    attr_reader :stat

    def date = @stat.day

    def title
      "#{Diary::DayCell::WEEKDAYS[(date.wday + 6) % 7]} #{date.day} " \
        "#{Window::MONTHS[date.month - 1]}"
    end

    def rows
      out = [
        { label: "In target", value: "#{@stat.pct_target.round}%" },
        { label: "Below #{Glucose::Units.format(Glucose::Buckets::VERY_LOW_MGDL, units: units)}",
          value: "#{@stat.pct_vlow.round(1)}%" }
      ]
      out << { label: "Time in automated", value: "#{@stat.auto_pct.round}%" } if @stat.auto_pct
      out + [
        { label: "Average",
          value: Glucose::Units.format(@stat.avg_mgdl, units: units, with_unit: true) },
        { label: "Insulin", value: format("%.1f U", @stat.total_units) },
        { label: "Bolus / basal",
          value: "#{format('%.1f', @stat.bolus_units)} / #{format('%.1f', @stat.basal_units)} U" }
      ]
    end

    def tags = @document.tags_by_day[date] || []

    def trace
      @trace ||= Charts::DayTrace.new(@document.readings_by_day[date] || [],
                                      low: @document.low, high: @document.high, units: units)
    end

    def bolus = @bolus ||= Charts::BolusBars.new(treatments)

    def basal
      @basal ||= Charts::BasalPath.new(date, temp_basals: treatments.select { it.kind == "temp_basal" },
                                       profile: @document.basal_profile_for(date))
    end

    private

    def units = @document.units

    def treatments = @treatments ||= (@document.treatments_by_day[date] || [])
  end
end
