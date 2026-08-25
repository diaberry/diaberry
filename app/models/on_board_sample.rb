# One sample of what the loop said was on board — insulin and carbs both, as
# the loop itself computed them and dosed on them (SPEC §3.6b, §5.8). Diaberry
# never works these out for itself: `iob` here is a net figure that includes
# the temp-basal deviation, so it goes **negative** whenever the loop has been
# holding delivery back, and no local reconstruction can produce that.
#
# A busy loop uploads ~551 documents a day, so like `glucose_readings` this is
# never read without a bounded `day` filter (SPEC §11.2).
class OnBoardSample < ApplicationRecord
  scope :on,      ->(date) { where(day: date) }
  scope :between, ->(from, to) { where(day: from..to) }
  scope :chronological, -> { order(:sampled_at) }

  # Sync is idempotent: the same devicestatus document upserts onto the same
  # row. Keyed on the document's `_id`, never on the timestamp — the loop
  # uploads in bursts and two documents can carry the same one.
  IMPORT_COLUMNS = %i[sampled_at day iob basal_iob bolus_iob cob device source_uid].freeze

  def self.import(rows)
    return 0 if rows.empty?
    blank = IMPORT_COLUMNS.index_with(nil)
    rows.each_slice(500).sum do |batch|
      padded = batch.map { blank.merge(it.symbolize_keys) }
      upsert_all(padded, unique_by: :source_uid, record_timestamps: true).length
    end
  end
end
