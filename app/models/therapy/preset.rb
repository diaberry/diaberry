module Therapy
  # One preset the user built on their phone: `Adjustment · Sleep`,
  # `Temp Target · Walk`, Loop's `Preset · Cruise` (SPEC §3.18, §8.11.5).
  #
  # These are the *definitions*. When one actually runs it arrives at the
  # Beacon door as a treatment and the day's adjustments lane draws it
  # (§8.3.5) — and the two are deliberately never joined: Diaberry displays
  # what the wire carries.
  class Preset < ApplicationRecord
    self.table_name = "therapy_presets"

    KINDS = %w[adjustment temp_target preset].freeze

    encrypts :name

    belongs_to :sheet, class_name: "Therapy::Sheet", foreign_key: :therapy_sheet_id,
               inverse_of: :presets
    has_many :settings, -> { order(:id) }, class_name: "Therapy::Setting",
             foreign_key: :therapy_preset_id, dependent: :destroy, inverse_of: :preset

    validates :kind, inclusion: { in: KINDS }
    validates :name, presence: true

    scope :ordered, -> { order(:position, :id) }

    # The prefix on the group's caption comes from the tree, so the app's own
    # word for it is the one on screen: "Adjustment · Sleep" for Trio,
    # "Preset · Sleep" for Loop.
    def caption(tree = sheet.tree)
      prefix = tree.preset_template(kind)&.caption || kind.humanize
      "#{prefix} · #{name}"
    end

    # A preset's settings are keyed off its id, so two presets called Sleep
    # never collide and renaming one does not orphan its values.
    def setting_key(row_id) = "preset:#{id}/#{row_id}"

    def template(tree = sheet.tree) = tree.preset_template(kind)
  end
end
