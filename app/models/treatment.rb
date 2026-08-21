class Treatment < ApplicationRecord
  KINDS = %w[bolus smb carbs temp_basal profile_basal note other].freeze

  BOLUS_KINDS = %w[bolus smb].freeze

  scope :on,      ->(date) { where(day: date) }
  scope :between, ->(from, to) { where(day: from..to) }
  scope :chronological, -> { order(:occurred_at) }
  scope :boluses, -> { where(kind: BOLUS_KINDS) }
  scope :temp_basals, -> { where(kind: "temp_basal") }

  def self.import(rows)
    return 0 if rows.empty?
    rows.each_slice(500).sum do |batch|
      upsert_all(batch, unique_by: :source_uid, record_timestamps: true).length
    end
  end

  def minute_of_day(timezone = Current.timezone)
    local = occurred_at.in_time_zone(timezone)
    local.hour * 60 + local.min
  end

  def bolus? = BOLUS_KINDS.include?(kind)
end
