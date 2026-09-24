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
  #
  # `zones` is the user's timeline; a caller recomputing many days passes it
  # once rather than reading `zone_periods` again per day.
  def self.recompute(day, user: User.sole_user, zones: nil)
    attributes = attributes_for(day, user: user, zones: zones)
    if attributes.nil?
      find_by(day: day)&.destroy
      return nil
    end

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

  # What `recompute` would write for a day, written nowhere: nil when the day
  # has no rows. `bin/rails zones:verify` compares it with what is stored.
  def self.attributes_for(day, user: User.sole_user, zones: nil)
    low  = user&.low_mgdl  || 70.0
    high = user&.high_mgdl || 180.0
    zones ||= Zones::Timeline.for(user)

    readings = GlucoseReading.on(day).chronological.pluck(:measured_at, :value_mgdl)
    treatments = Treatment.on(day).chronological.to_a
    return nil if readings.empty? && treatments.empty?

    values = readings.map(&:last)
    stats = Glucose::Stats.new(values, low: low, high: high)
    interval = detect_interval(readings.map(&:first))
    minutes = minutes_elapsed(day, zones)
    expected = [ (minutes / interval.to_f).round, 1 ].max

    basal = Charts::BasalPath.new(day, zones: zones,
                                  temp_basals: treatments.select { it.kind == "temp_basal" })

    {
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
      hourly: hourly_from(readings, low: low, high: high, zones: zones)
    }
  end

  # The day vector (SPEC §3.7): 24 entries, one per local hour, each
  # `[count, mean_mgdl, sd_mgdl, n_below, n_above]`, with an empty hour reading
  # `[0, nil, nil, 0, 0]`. `readings` is `[[measured_at, value_mgdl], …]` —
  # pure, so the recompute above and the planted-effect suite compute the same
  # column without a database between them.
  #
  # The edges are `Glucose::Buckets`': below is `< low`, above is `> high`, and
  # `low ≤ v ≤ high` is in range, which is what makes `DayVector#tir` exact.
  # The hour is the clock's, not the day's elapsed hours (SPEC §4.4): on the
  # two DST days an hour holds none or twice its readings, and a 41-hour day
  # after a flight west counts seventeen of its hours twice. That is the truth
  # of that day and is stored as such.
  def self.hourly_from(readings, low:, high:, zones:)
    zones = Zones::Timeline.coerce(zones)
    buckets = Array.new(24) { [] }
    readings.each { |measured_at, value| buckets[zones.clock_minute(measured_at) / 60] << value }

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
  # minutes it really had — 1380 or 1500 on the DST switch days, and whatever
  # a flight made of it. A date the clock jumped over has none, and finds no
  # rows to recompute.
  def self.minutes_elapsed(day, zones)
    zones = Zones::Timeline.coerce(zones)
    now = Time.current
    return zones.minutes(day) unless zones.day_of(now) == day
    [ ((now - zones.bounds(day).first) / 60).round, 1 ].max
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
    return nil unless minutes_of_day.positive?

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

  # A hole worth drawing, and `gap_minutes` is a total rather than a stretch:
  # a healthy sensor loses a dozen single reads a day to a phone left in
  # another room, which summed to over half an hour and drew a slice on every
  # cell of every month. Three hours cannot be reached that way — it is one
  # real hole — and it is the first size the slice is wide enough to see
  # (SPEC §8.2.2).
  GAP_WORTH_SHOWING = 180

  def gap?(threshold = GAP_WORTH_SHOWING) = gap_minutes >= threshold

  def any_readings? = readings_count.positive?

  def bucket_percentages
    { vlow: pct_vlow, low: pct_low, target: pct_target, high: pct_high, vhigh: pct_vhigh }
  end
end
