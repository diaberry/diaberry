# The two ends of everything there is (SPEC §8.2) — two min/max over the
# aggregate table, never the readings (SPEC §11).
#
# Memoised per request through `Current.history`, because more than one thing
# asks: the period control on all five windowed screens greys its ‹ against it,
# and the diary's empty panel names the dates it returns.
class History
  def self.current = new

  def first_day = span[:first]
  def last_day  = span[:last]

  def any? = first_day.present?

  # Is there a single day with readings on it older than this window? The back
  # arrow is live exactly when the answer is yes — including across a hole, so
  # a gap in the middle of a history is something you can still walk past.
  def anything_before?(window) = any? && window.start_date > first_day

  # What the arrow and the empty panel's copy depend on, for a screen's etag:
  # a sidecar import walks the first day backwards behind an open page.
  def cache_key = [ first_day, last_day ]

  private

  def span
    @span ||= { first: DayStat.with_readings.minimum(:day),
                last: DayStat.with_readings.maximum(:day) }
  end
end
