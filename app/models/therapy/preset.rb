module Therapy
  # One preset the user built on their phone: `Override · Sleep`,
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

    # `draft?` is "being set up": added after tracking began and not yet
    # created. Its rows save plainly and nothing about it is logged, because a
    # preset that has never run has changed nothing (§8.11.5).

    # The user creates it. From here on it is one of the settings: a change
    # to it is logged and can be monitored, and the timeline gets one line saying
    # it now exists.
    def finish!(on: Current.today)
      return false unless draft?

      transaction do
        update!(draft: false)
        Therapy::Change.record_preset!(sheet: sheet, preset: self, kind: "preset_added", on: on)
      end
      true
    end

    # Taking one away is a change too, unless it was still being set up and so
    # never reached the timeline. The line is written first: it reads the name.
    def remove!
      transaction do
        unless draft?
          Therapy::Change.record_preset!(sheet: sheet, preset: self, kind: "preset_removed")
        end
        destroy!
      end
    end

    # The prefix on the group's caption comes from the tree, so the app's own
    # word for it is the one on screen: "Override · Sleep" for Trio,
    # "Preset · Sleep" for Loop.
    def caption(tree = sheet.tree) = "#{kind_caption(tree)} · #{name}"

    # Just the app's word for the kind: "Override", "Temp Target", "Preset".
    def kind_caption(tree = sheet.tree) = tree.preset_template(kind)&.caption || kind.humanize

    # A preset's settings are keyed off its id, so two presets called Sleep
    # never collide and renaming one does not orphan its values.
    def setting_key(row_id) = "preset:#{id}/#{row_id}"

    def template(tree = sheet.tree) = tree.preset_template(kind)
  end
end
