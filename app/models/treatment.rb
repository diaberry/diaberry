class Treatment < ApplicationRecord
  KINDS = %w[bolus smb carbs temp_basal profile_basal note other].freeze

  BOLUS_KINDS = %w[bolus smb].freeze

  scope :on,      ->(date) { where(day: date) }
  scope :between, ->(from, to) { where(day: from..to) }
  scope :chronological, -> { order(:occurred_at) }
  scope :boluses, -> { where(kind: BOLUS_KINDS) }
  scope :temp_basals, -> { where(kind: "temp_basal") }
  # Grams, wherever they are recorded. A meal bolus is `kind: "bolus"` carrying
  # carbs, so keying off the kind would miss most of the food (SPEC §5.6).
  scope :carb_entries, -> { where(arel_table[:carbs].gt(0)) }

  # Upsert keys must be uniform, so every row is padded to the full set.
  IMPORT_COLUMNS = %i[
    occurred_at day kind insulin carbs rate duration_min automatic label source_uid raw
  ].freeze

  def self.import(rows)
    return 0 if rows.empty?
    blank = IMPORT_COLUMNS.index_with(nil).merge(automatic: false)
    rows.each_slice(500).sum do |batch|
      padded = batch.map { blank.merge(it.symbolize_keys) }
      upsert_all(padded, unique_by: :source_uid, record_timestamps: true).length
    end
  end

  def minute_of_day(timezone = Current.timezone)
    local = occurred_at.in_time_zone(timezone)
    local.hour * 60 + local.min
  end

  def bolus? = BOLUS_KINDS.include?(kind)

  def carbs? = carbs.to_f.positive?
end
