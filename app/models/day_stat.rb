# One row per day that has data — the read model behind every multi-day
# screen. Raw readings are only ever queried for a single day or a bounded
# percentile window (SPEC §3.7, §11).
class DayStat < ApplicationRecord
  DEFAULT_INTERVAL_MIN = 5
  SENSOR_PARTIAL_BELOW = 85.0
  SENSOR_POOR_BELOW    = 70.0

  scope :between, ->(from, to) { where(day: from..to) }
  scope :chronological, -> { order(:day) }
  # A row exists for a day the sync touched, which is not the same as a day
  # that has readings in it.
  scope :with_readings, -> { where("readings_count > 0") }
  scope :stale_for, ->(low, high) {
    where.not(range_low_mgdl: low).or(where.not(range_high_mgdl: high))
  }

  def self.for_window(window)
    between(window.start_date, window.end_date).chronological.index_by(&:day)
  end

  # Recompute one day from raw rows. One pass over that day's readings plus
  # its treatments; called after every sync for the days it touched.
  def self.recompute(day, user: User.sole_user)
    low  = user&.low_mgdl  || 70.0
    high = user&.high_mgdl || 180.0
    timezone = user&.timezone || "UTC"

    readings = GlucoseReading.on(day).chronological.pluck(:measured_at, :value_mgdl)
    treatments = Treatment.on(day).chronological.to_a

    if readings.empty? && treatments.empty?
      find_by(day: day)&.destroy
      return nil
    end

    values = readings.map(&:last)
    stats = Glucose::Stats.new(values, low: low, high: high)
    interval = detect_interval(readings.map(&:first))
    minutes = minutes_elapsed(day, timezone)
    expected = [ (minutes / interval.to_f).round, 1 ].max

    basal = Charts::BasalPath.new(day, timezone: timezone,
                                  temp_basals: treatments.select { it.kind == "temp_basal" })

    attributes = {
      day: day,
      readings_count: readings.length,
      expected_count: expected,
      avg_mgdl: stats.average_mgdl,
      sd_mgdl: stats.sd_mgdl,
      min_mgdl: stats.min_mgdl,
      max_mgdl: stats.max_mgdl,
      pct_vlow: stats.pct(:vlow),
      pct_low: stats.pct(:low),
      pct_target: stats.pct(:target),
      pct_high: stats.pct(:high),
      pct_vhigh: stats.pct(:vhigh),
      bolus_units: treatments.select(&:bolus?).sum { it.insulin.to_f },
      basal_units: basal.total_units,
      carbs_g: treatments.sum { it.carbs.to_f },
      auto_pct: automated_pct(basal, treatments, minutes),
      gap_minutes: [ (expected - readings.length) * interval, 0 ].max,
      sensor_pct: [ readings.length * 100.0 / expected, 100.0 ].min,
      range_low_mgdl: low,
      range_high_mgdl: high,
      hourly: hourly_from(readings, low: low, high: high, timezone: timezone)
    }

    # Two writers can race to create the same day (a backfill window and a
    # range-change recompute overlap on it); the unique index on day turns the
    # loser's insert into RecordNotUnique, and the loser updates instead.
    begin
      row = find_or_initialize_by(day: day)
      row.update!(attributes.except(:day))
      row
    rescue ActiveRecord::RecordNotUnique
      find_by!(day: day).tap { it.update!(attributes.except(:day)) }
    end
  end

  # The day vector (SPEC §3.7): 24 entries, one per local hour, each
  # `[count, mean_mgdl, sd_mgdl, n_below, n_above]`, with an empty hour reading
  # `[0, nil, nil, 0, 0]`. `readings` is `[[measured_at, value_mgdl], …]` —
  # pure, so the recompute above and the planted-effect suite compute the same
  # column without a database between them.
  #
  # The edges are `Glucose::Buckets`': below is `< low`, above is `> high`, and
  # `low ≤ v ≤ high` is in range, which is what makes `DayVector#tir` exact.
  # On the two DST days an hour holds none or twice its readings; that is the
  # truth of that day and is stored as such.
  def self.hourly_from(readings, low:, high:, timezone:)
    zone = ActiveSupport::TimeZone[timezone] || Time.zone
    buckets = Array.new(24) { [] }
    readings.each { |measured_at, value| buckets[measured_at.in_time_zone(zone).hour] << value }

    buckets.map do |values|
      next [ 0, nil, nil, 0, 0 ] if values.empty?

      mean = values.sum.to_f / values.length
      sd = Math.sqrt(values.sum { (it - mean)**2 } / values.length)
      [ values.length, mean.round(2), sd.round(2),
        values.count { it < low }, values.count { it > high } ]
    end
  end

  # Today is only partly over, so its expectations are only partly due: sensor
  # wear and time in automated are measured against the minutes that have
  # actually passed (SPEC §4.4). A finished day is measured against the
  # minutes it really had — 1380 or 1500 on the DST switch days.
  def self.minutes_elapsed(day, timezone)
    zone = ActiveSupport::TimeZone[timezone] || Time.zone
    now = Time.current.in_time_zone(zone)
    return Diaberry::DayLength.minutes(day, zone) unless now.to_date == day
    [ ((now - now.beginning_of_day) / 60).round, 1 ].max
  end

  # The sensor's own cadence, as the median gap between samples. Most CGMs
  # report every 5 minutes; some every 1 or 15.
  def self.detect_interval(timestamps)
    return DEFAULT_INTERVAL_MIN if timestamps.length < 3
    gaps = timestamps.each_cons(2).map { |a, b| ((b - a) / 60.0).round }.reject { it <= 0 }
    return DEFAULT_INTERVAL_MIN if gaps.empty?
    gaps.sort!
    median = gaps[gaps.length / 2]
    median.clamp(1, 60)
  end

  def self.automated_pct(basal, treatments, minutes_of_day)
    smbs = treatments.count { it.kind == "smb" }
    return nil if !basal.any_automated? && smbs.zero?
    covered = basal.automated_minutes
    return nil if covered.zero? && smbs.zero?
    [ covered * 100.0 / minutes_of_day, 100.0 ].min
  end

  def total_units = bolus_units + basal_units

  def tir = pct_target

  def pct_low_total  = pct_vlow + pct_low
  def pct_high_total = pct_high + pct_vhigh

  # Which side of the range dominates — decides whether an off-target day
  # reads coral or violet.
  def dominant_side = pct_low_total >= pct_high_total ? :low : :high

  def cv
    return nil if avg_mgdl.nil? || avg_mgdl.zero? || sd_mgdl.nil?
    sd_mgdl / avg_mgdl * 100
  end

  def sensor_partial? = sensor_pct < SENSOR_PARTIAL_BELOW

  # A hole worth drawing. Half an hour is about where a missing sensor stops
  # being the ordinary shrug of a warm-up or a lost signal and starts being a
  # reason the day's numbers read the way they do (SPEC §8.2.2).
  GAP_WORTH_SHOWING = 30

  def gap?(threshold = GAP_WORTH_SHOWING) = gap_minutes >= threshold

  # "40 min with no data" / "4.5 h with no data". Hours to one decimal, and a
  # trailing .0 dropped, because "2 h" is what a person would say.
  def gap_label
    return "#{gap_minutes} min with no data" if gap_minutes < 60

    hours = (gap_minutes / 60.0).round(1)
    "#{hours == hours.to_i ? hours.to_i : hours} h with no data"
  end

  def any_readings? = readings_count.positive?

  def bucket_percentages
    { vlow: pct_vlow, low: pct_low, target: pct_target, high: pct_high, vhigh: pct_vhigh }
  end
end
