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
    # `kept_defaults` — **no longer written.** One entry per section confirmed
    #                   before the start; sheets started before 2026-09-11
    #                   still hold them, and the timeline skips them (§8.11.6).
    # `app_switched` — "Switched from Trio to Loop", in the new sheet's log.
    # `preset_added` — an override, temp target or preset the user finished
    #                  building after tracking began: starting to use something
    #                  they did not have is a change (SPEC §8.11.5).
    # `preset_removed` — and taking one away. Neither is written for a preset
    #                  that was still being set up, which never reached the
    #                  timeline, nor before tracking began.
    KINDS = %w[change written_down origin kept_defaults app_switched
               preset_added preset_removed].freeze

    encrypts :setting_name
    # Which override, temp target or preset a line is about — `Override · Sleep`,
    # as it read when the line was written — or nil for a setting of the app's
    # own. Kept on the line for the reason `setting_name` is: the preset may be
    # gone or renamed by the time anyone reads it.
    encrypts :group_name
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
    # made, so it never triggers "you changed something today" — and neither
    # is a section's defaults kept before the start.
    scope :real_changes, -> { where.not(kind: %w[origin kept_defaults]) }
    # What the timeline shows. Everything settled before the start is the
    # origin's one line, so a legacy `kept_defaults` entry adds nothing to it.
    scope :shown, -> { where.not(kind: "kept_defaults") }

    # The number this entry moved off was the app's, not the user's: Diaberry
    # filled it in from the tree and nobody ever said it was right. Nil on an
    # entry written before the column existed, which does not know and so says
    # nothing (§8.11.4).
    def from_default? = from_default == true

    def origin? = kind == "origin"
    def kept_defaults? = kind == "kept_defaults"
    def first_write? = kind == "written_down"
    # A line about a preset as a whole rather than one of its rows.
    def preset_line? = %w[preset_added preset_removed].include?(kind)

    # What the editor sent could not be read as a value of this row's type, or
    # was not a change at all. Both are refusals rather than errors: the change
    # sheet's own gates mean neither is reachable by using the page.
    class NotAChange < StandardError; end

    # One setting written down, in one transaction (SPEC §8.11.3).
    #
    # The setting is patched and — only once tracking has started — an entry is
    # appended. Before the start nothing is logged at all: the user is still
    # filling the sheet in, and a change to a value that was never written
    # down is not a change (§8.11.6).
    def self.record!(sheet:, key:, value:, extra: {}, units: nil, reason: nil, on: nil)
      setting = sheet.setting(key)
      raise NotAChange, "no such setting" if setting.nil?

      row = setting.row(sheet.tree)
      raise NotAChange, "no such row" if row.nil?

      units ||= Current.user&.units
      wanted = Input.read(row, value, extra: extra, units: units)
      raise NotAChange, "unreadable" if wanted == Input::UNREADABLE
      raise NotAChange, "the same value" if Value.same?(row, setting.data, wanted, units: units)

      transaction { write!(sheet, setting, row, wanted, reason, on || Current.today) }
    end

    # The value rows and the log are written together or not at all.
    #
    # Returns the **entry**, or nil before tracking has started — the Therapy
    # door needs its id and its date to start an experiment about it
    # (SPEC §8.11.3), and before the sheet has started there is nothing to
    # monitor because nothing was logged.
    def self.write!(sheet, setting, row, wanted, reason, on)
      was_blank = setting.blank?
      # Read before the patch, because the patch is what destroys it: whether
      # the number being moved off was the app's own shipped value, filled in
      # by Diaberry and never confirmed by anybody (SPEC §8.11.4). The timeline
      # says so, and it is not recoverable afterwards — the same number could
      # equally be one the user wrote down and meant.
      was_shipped = setting.state == "default"
      previous = setting.data
      setting.update!(data: wanted, state: "own", changed_on: on)
      return nil unless sheet.started?
      # An override still being set up has never run, so filling it in changes
      # nothing: the one line comes when the user says it is done (§8.11.5).
      return nil if setting.preset&.draft?

      sheet.entries.create!(
        kind: was_blank ? "written_down" : "change",
        setting_key: setting.key, setting_name: row.name, changed_on: on,
        old_value: was_blank ? nil : JSON.dump(previous), new_value: JSON.dump(wanted),
        from_default: was_shipped, reason: reason.presence,
        # Which preset this row belongs to, as it reads now: the line has to say
        # so for as long as it exists, whatever becomes of the preset (§8.11.4).
        group_name: setting.preset&.caption(sheet.tree)
      )
    end

    # A preset finished or taken away: one line about the whole of it, written
    # only once tracking has begun — before that the origin line is the record.
    # Returns the entry, or nil when nothing was written.
    def self.record_preset!(sheet:, preset:, kind:, on: nil)
      return nil unless sheet.started?

      caption = preset.caption(sheet.tree)
      sheet.entries.create!(kind: kind, changed_on: on || Current.today,
                            setting_key: "preset:#{preset.id}", setting_name: caption,
                            group_name: caption)
    end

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
