module Reports
  # Everything a report renders, gathered once. Reports store the period and
  # the section toggles, never rendered output — the charts are drawn from the
  # database when the report is opened (SPEC §3.11).
  class Document
    def initialize(report, user: Current.user)
      @report = report
      @user = user
    end

    attr_reader :report

    def window
      @window ||= Window.new(start_date: @report.period_start, days: @report.days,
                             today: Current.today)
    end

    def units = @user.units
    def low = @user.low_mgdl
    def high = @user.high_mgdl

    def stats = @stats ||= DayStat.between(window.start_date, window.end_date).chronological.to_a

    def aggregate = @aggregate ||= Glucose::Aggregate.new(stats, days: window.length)

    def any? = aggregate.any?

    def readings
      @readings ||= GlucoseReading.between(window.start_date, window.end_date)
                                  .order(:day, :measured_at)
                                  .pluck(:measured_at, :day, :value_mgdl)
                                  .map do |at, day, value|
        { minute: zones.clock_minute(at), day: day, value: value, at: at }
      end
    end

    def readings_by_day = @readings_by_day ||= readings.group_by { it[:day] }

    # ---- sections ---------------------------------------------------------

    def identity_rows
      [
        { label: "Name", value: @user.name },
        { label: "Date of birth",
          value: @user.date_of_birth ? I18n.l(@user.date_of_birth, format: "%-d %B %Y") : "Not given" },
        # The date the type used to sit at. A clinician reads how long this has
        # been going on; the type told them nothing the numbers do not.
        *([ { label: "Diagnosed",
              value: I18n.l(@user.diagnosed_on, format: "%-d %B %Y") } ] if @user.diagnosed_on),
        { label: "Period", value: period_sentence },
        { label: "Sensor wear", value: "#{aggregate.sensor_pct.round}%" },
        { label: "Target range",
          value: "#{Glucose::Units.range_label(low, high, units: units)} #{Glucose::Units.label(units)}" }
      ]
    end

    # "7 of these days are in New York time." — nil for a period lived at
    # home (SPEC §8.7).
    def zone_note = Zones::Footnote.for(window.dates, zones: zones, home: @user.timezone)

    def period_sentence
      "#{format_date(window.start_date)} to #{format_date(window.end_date)} (#{window.length} days)"
    end

    # The consensus goals, so a clinician can see at a glance what was met.
    def range_bands
      [
        { key: :vhigh, goal: "< 5%" },
        { key: :high, goal: "< 25%" },
        { key: :target, goal: "≥ 70%" },
        { key: :low, goal: "< 4%" },
        { key: :vlow, goal: "< 1%" }
      ].map do |band|
        percent = aggregate.pct(band[:key])
        {
          key: band[:key],
          label: Glucose::Buckets.label(band[:key]),
          range: Glucose::Buckets.range_label(band[:key], low: low, high: high, units: units),
          goal: band[:goal],
          percent: percent.round,
          met: goal_met?(band[:key], percent)
        }
      end
    end

    def metric_tiles
      [
        { label: "Average glucose",
          value: Glucose::Units.format(aggregate.average_mgdl, units: units),
          unit: Glucose::Units.label(units),
          goal: "Goal: under #{Glucose::Aggregate::GOOD_AVG_LABELS.fetch(units)}",
          met: aggregate.average_mgdl.present? && aggregate.average_mgdl < Glucose::Aggregate::GOOD_AVG_MGDL },
        { label: "Glucose management indicator", value: number(aggregate.gmi, 1), unit: "%",
          goal: "Goal: under 7%",
          met: aggregate.gmi.present? && aggregate.gmi < Glucose::Aggregate::GOOD_GMI },
        { label: "Variability", value: number(aggregate.cv, 0), unit: "%",
          goal: "Goal: 36% or less", met: aggregate.cv_met? },
        { label: "Sensor active", value: number(aggregate.sensor_pct, 0), unit: "%",
          goal: "Goal: 70% or more", met: aggregate.sensor_pct >= 70 }
      ]
    end

    def insulin_rows
      rows = [
        { label: "Average insulin", value: format("%.1f U", aggregate.insulin_per_day) },
        { label: "Average bolus", value: format("%.1f U", aggregate.bolus_per_day) },
        { label: "Average basal", value: format("%.1f U", aggregate.basal_per_day) }
      ]
      rows << { label: "Time in automated", value: "#{aggregate.auto_pct.round}%" } if aggregate.automated?
      rows
    end

    # Paper mode: the same insights, without the links that add questions.
    def insights = @insights ||= Insights::Engine.for(insight_context)

    def agp
      @agp ||= Charts::Agp.for(nil, low: low, high: high, units: units, readings: readings)
    end

    def profiles
      @profiles ||= stats.select(&:any_readings?).map do |stat|
        Charts::MiniProfile.new(date: stat.day, readings: readings_by_day[stat.day] || [],
                                low: low, high: high, tir: stat.pct_target)
      end
    end

    def profile_padding = profiles.any? ? profiles.first.weekday_index : 0

    # One row per day, newest first.
    def day_pages
      @day_pages ||= stats.select(&:any_readings?).reverse.map { DayPage.new(it, self) }
    end

    def question_lines = @report.question_lines

    def treatments_by_day
      @treatments_by_day ||= Treatment.between(window.start_date, window.end_date)
                                      .chronological.group_by(&:day)
    end

    def tags_by_day = @tags_by_day ||= DayTag.names_by_day(window.dates)

    # The scheduled-basal snapshot each day page draws under its temp basals.
    # One query for the whole report; the table holds one row per profile
    # change, so it stays tiny for life.
    def basal_profile_for(date)
      cutoff = zones.bounds(date).last
      basal_profiles.reverse_each.find { it.starts_at < cutoff } || basal_profiles.first
    end

    private

    # Which clock every moment in the period was on (SPEC §4.4).
    def zones = @zones ||= Zones::Timeline.for(@user)

    def basal_profiles = @basal_profiles ||= BasalProfile.chronological.to_a

    def insight_context
      Insights::Context.new(window: window, dates: window.to_a, stats: stats, low: low,
                            high: high, units: units, zones: zones,
                            previous: Glucose::Aggregate.for_window(window.previous),
                            readings: readings)
    end

    def goal_met?(key, percent)
      case key
      when :vhigh then percent < 5
      when :high then percent < 25
      when :target then percent >= 70
      when :low then percent < 4
      when :vlow then percent < 1
      end
    end

    def number(value, precision)
      return "—" if value.nil?
      format("%.#{precision}f", value)
    end

    def format_date(date) = "#{date.day} #{Window::MONTHS[date.month - 1]}"
  end
end
