module Therapy
  # One line of the timeline (SPEC §3.20, §8.11.4).
  #
  # The timeline is the actual product: the sheet exists so this can be written
  # cheaply. When the user asks *"what did I change before that good week"*,
  # these rows answer.
  #
  # **The delta is not stored.** `old_value` and `new_value` are kept and the
  # line the user reads — `30 → 90 min`, `07:30 · 5.3 → 5.0 mmol/L`,
  # `3 segments changed` — is computed at render time through the one
  # formatter, so switching display unit or fixing a piece of copy applies to
  # entries written a year ago.
  #
  # `setting_name` is denormalised beside `setting_key` for the same reason in
  # reverse: the log has to survive a row being renamed in the tree, or a
  # preset being removed.
  class Change < ApplicationRecord
    self.table_name = "therapy_changes"

    # `change` — a value the user replaced.
    # `written_down` — the first time a blank row got a value, after tracking
    #                  began. Filling a blank *before* the start writes nothing.
    # `origin` — "You wrote your settings down", the day tracking began.
    # `kept_defaults` — one entry for a whole section's worth of defaults the
    #                   user confirmed in a single tap, not one per row.
    # `app_switched` — "Switched from Trio to Loop", in the new sheet's log.
    KINDS = %w[change written_down origin kept_defaults app_switched].freeze

    encrypts :setting_name
    encrypts :old_value
    encrypts :new_value
    encrypts :reason

    belongs_to :sheet, class_name: "Therapy::Sheet", foreign_key: :therapy_sheet_id,
               inverse_of: :entries

    validates :kind, inclusion: { in: KINDS }
    validates :changed_on, presence: true

    # Newest first, and within a day the newest write first: several changes on
    # one day share one dot and one date, and stack under it.
    scope :newest_first, -> { order(changed_on: :desc, id: :desc) }
    scope :on_day, ->(date) { where(changed_on: date) }
    # What the same-day warning counts. The origin is not a change the user
    # made, so it never triggers "you changed something today".
    scope :real_changes, -> { where.not(kind: "origin") }

    def origin? = kind == "origin"
    def kept_defaults? = kind == "kept_defaults"
    def first_write? = kind == "written_down"

    def old_data = parse(old_value)
    def new_data = parse(new_value)

    def old_data=(object)
      self.old_value = dump(object)
    end

    def new_data=(object)
      self.new_value = dump(object)
    end

    private

    def parse(raw)
      return nil if raw.blank?
      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def dump(object) = object.nil? ? nil : JSON.dump(object)
  end
end
