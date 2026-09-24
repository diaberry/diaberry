# One CGM sample. The big table: five years is roughly half a million rows,
# so nothing here is ever loaded without a bounded `day` filter (SPEC §11).
class GlucoseReading < ApplicationRecord
  scope :on,      ->(date) { where(day: date) }
  scope :between, ->(from, to) { where(day: from..to) }
  scope :chronological, -> { order(:measured_at) }

  # Sync is idempotent: the same Nightscout document upserts onto the same row.
  IMPORT_COLUMNS = %i[measured_at value_mgdl trend source_uid day].freeze

  def self.import(rows)
    return 0 if rows.empty?
    blank = IMPORT_COLUMNS.index_with(nil)
    rows.each_slice(500).sum do |batch|
      padded = batch.map { blank.merge(it.symbolize_keys) }
      upsert_all(padded, unique_by: :source_uid, record_timestamps: true).length
    end
  end

  # What the clock said, for time-of-day slotting (SPEC §4.4).
  def minute_of_day(zones = Current.zones) = Zones::Timeline.coerce(zones).clock_minute(measured_at)

  def bucket(low:, high:) = Glucose::Buckets.classify(value_mgdl, low: low, high: high)
end
