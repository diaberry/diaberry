module Therapy
  # The standing value of one setting (SPEC §3.19, §8.11). What the sheet
  # reads; the log beside it is what the timeline reads.
  #
  # `value` is JSON in an encrypted column, because the shape depends on the
  # row's type and one column has to hold all of them: a number, a boolean, a
  # string, `{on:, val:}` for a `boolnum`, `[lo, hi]` for a `range`, or
  # `[{t:, v:}, …]` for a schedule — where `v` is itself a pair on a
  # range-valued one.
  class Setting < ApplicationRecord
    self.table_name = "therapy_settings"

    STATES = %w[blank default own].freeze

    # Health data, every field of it (SPEC §6.3). A basal rate says as much
    # about a person as a glucose reading does.
    encrypts :value

    belongs_to :sheet, class_name: "Therapy::Sheet", foreign_key: :therapy_sheet_id,
               inverse_of: :settings
    belongs_to :preset, class_name: "Therapy::Preset", foreign_key: :therapy_preset_id,
               optional: true, inverse_of: :settings

    validates :key, presence: true
    validates :state, inclusion: { in: STATES }

    scope :blank_rows, -> { where(state: "blank") }
    scope :on_defaults, -> { where(state: "default") }
    scope :own, -> { where(state: "own") }

    # Nobody has written this down, so the sheet reads "—" and the first run
    # counts it.
    def blank? = state == "blank"

    # The app's shipped value standing in until the user confirms or changes
    # it. The change sheet says so: "Trio's default, not yours yet".
    def on_default? = state == "default"

    def own? = state == "own"

    # The value, out of its JSON. Nil while the row is blank.
    def data
      return nil if value.blank?
      JSON.parse(value)
    rescue JSON::ParserError
      nil
    end

    def data=(object)
      self.value = object.nil? ? nil : JSON.dump(object)
    end

    # Whether a value has actually been written down, whatever it is. A stored
    # `false` or `0` is a value; a blank row is not.
    def written_down? = !blank?

    # Which tree row this is, or nil for a row of a preset the user has since
    # removed — the setting goes with the preset, so that should not happen,
    # and reading a stale key must not raise if it does.
    def row(tree = sheet.tree)
      return tree.row(key) if therapy_preset_id.nil?

      template = tree.preset_template(preset&.kind)
      template&.rows&.find { it.id == key.split("/").last }
    end
  end
end
