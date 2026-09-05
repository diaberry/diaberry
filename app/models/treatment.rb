class Treatment < ApplicationRecord
  # The three adjustment kinds are what the user told the loop to do, as
  # against what the loop then did (SPEC §3.5, §8.3.5). They are additive:
  # nothing that reads a bolus, a temp basal or a note sees them.
  ADJUSTMENT_KINDS = %w[temp_target override profile_switch].freeze

  # What the person changed about the hardware, as against what they told the
  # loop to do (SPEC §3.5, §5.6). Additive in the same way: nothing that reads
  # a bolus, a temp basal, a note or an adjustment sees them.
  KIT_KINDS = %w[site_change sensor_start].freeze

  KINDS = (%w[bolus smb carbs temp_basal profile_basal note] +
           ADJUSTMENT_KINDS + KIT_KINDS + %w[other]).freeze

  BOLUS_KINDS = %w[bolus smb].freeze

  scope :on,      ->(date) { where(day: date) }
  scope :between, ->(from, to) { where(day: from..to) }
  scope :chronological, -> { order(:occurred_at) }
  scope :boluses, -> { where(kind: BOLUS_KINDS) }
  scope :temp_basals, -> { where(kind: "temp_basal") }
  scope :adjustments, -> { where(kind: ADJUSTMENT_KINDS) }
  scope :kit_events, -> { where(kind: KIT_KINDS) }

  # Upsert keys must be uniform, so every row is padded to the full set.
  IMPORT_COLUMNS = %i[
    occurred_at day kind insulin carbs rate duration_min automatic label source_uid raw
    percentage target_low target_high timeshift_min indefinite
  ].freeze

  def self.import(rows)
    return 0 if rows.empty?
    blank = IMPORT_COLUMNS.index_with(nil).merge(automatic: false, indefinite: false)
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

  def adjustment? = ADJUSTMENT_KINDS.include?(kind)

  def kit_event? = KIT_KINDS.include?(kind)

  def temporary_target? = kind == "temp_target"

  # When the run stops. Nil on an adjustment nobody gave an end time, which is
  # not the same as one that ended the moment it began — the lane draws those
  # to the right edge and the card says so rather than printing a duration.
  def ends_at
    return nil if indefinite? || duration_min.nil?
    occurred_at + duration_min.minutes
  end
end
