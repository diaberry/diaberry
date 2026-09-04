# Reads one day's `day_stats.hourly` column for a set of local hours
# (SPEC §3.7). Everything an experiment needs to compare a window of the day
# across six months comes from here, so nothing multi-day ever reaches for the
# readings table (SPEC §11.2).
#
# `hours` is always a Range of local hours, `0...24` for the whole day. A row
# whose `hourly` is nil — written before the column existed, or never
# recomputed — reads as a day with no data rather than as a day of zeroes: the
# UI says the sensor was off, which is the honest answer.
class DayVector
  HOURS = (0...24)

  def initialize(stat)
    @stat = stat
    @hourly = stat&.hourly
  end

  def present? = @hourly.is_a?(Array) && @hourly.length == 24

  def count(hours) = present? ? hours.sum { @hourly[it][0] } : 0
  def below(hours) = present? ? hours.sum { @hourly[it][3] } : 0
  def above(hours) = present? ? hours.sum { @hourly[it][4] } : 0

  # Exact, not estimated: in range is every reading that was neither below nor
  # above, so this agrees with `Glucose::Stats#tir` over the same readings to
  # the last decimal. Nil when the hours hold nothing to divide by.
  def tir(hours)
    c = count(hours)
    return nil if c.zero?
    (c - below(hours) - above(hours)) * 100.0 / c
  end

  # Readings seen against readings expected for those hours, capped at 100.
  # The day's own `expected_count` carries the sensor's detected cadence
  # (SPEC §4.6), spread evenly across the 24 hours.
  def coverage(hours)
    return 0.0 unless present?
    expected = hours.size * (@stat.expected_count / 24.0)
    [ count(hours) * 100.0 / expected, 100.0 ].min
  end

  # Pooled mean over the hours, weighted by how many readings each held.
  def mean(hours)
    c = count(hours)
    return nil if c.zero?
    hours.sum { |h| n, m, = @hourly[h]; n.zero? ? 0.0 : m * n } / c
  end

  # Pooled population SD from the per-hour mean, SD and count — the same
  # identity `Glucose::Aggregate#sd_mgdl` uses across days.
  def sd(hours)
    c = count(hours)
    return nil if c.zero?
    m = mean(hours)
    second = hours.sum { |h| n, mu, s, = @hourly[h]; n.zero? ? 0.0 : (s**2 + mu**2) * n } / c
    Math.sqrt([ second - m**2, 0.0 ].max)
  end
end
