module Therapy
  # One sheet per AID app the user has ever had (SPEC §3.17, §8.11).
  #
  # It is a sheet the user keeps by hand, so there is nothing here that reads
  # from a phone, from Nightscout or from an uploaded profile — and nothing
  # that could be added later without saying so out loud.
  class Sheet < ApplicationRecord
    self.table_name = "therapy_sheets"

    has_many :presets, -> { ordered }, class_name: "Therapy::Preset",
             foreign_key: :therapy_sheet_id, dependent: :destroy, inverse_of: :sheet
    has_many :settings, class_name: "Therapy::Setting",
             foreign_key: :therapy_sheet_id, dependent: :destroy, inverse_of: :sheet
    # `entries`, not `changes`: Active Record owns that word for dirty
    # tracking, and an entry is what the timeline calls one of these anyway.
    has_many :entries, -> { newest_first }, class_name: "Therapy::Change",
             foreign_key: :therapy_sheet_id, dependent: :destroy, inverse_of: :sheet

    validates :aid_app, inclusion: { in: User::AID_APPS }
    validates :aid_app, uniqueness: true

    # The sheet for the app the user is running now, made if it is not there
    # yet and filled from that app's tree on creation (§8.11.1). Nil in Sidecar
    # mode, where there is no app to keep a sheet for and no tab to show one.
    def self.current(user = Current.user)
      app = user&.aid_app
      return nil if app.blank?

      sheet = find_by(aid_app: app)
      return create_for(app) if sheet.nil?

      # A release can add a row to the tree; the sheet the user already has must
      # get it, or the row would read "—" and open onto a 404 (§8.11.1).
      Seed.top_up(sheet)
      sheet
    end

    def self.create_for(app)
      sheet = create!(aid_app: app)
      Seed.fill(sheet)
      # Once, here, and never again: a preset the app ships is on the user's
      # phone from the day they installed it, and one they remove from the
      # sheet must stay removed (§8.11.5).
      Seed.ship(sheet)
      sheet
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      # Two requests arriving together, which the unique index settles.
      find_by!(aid_app: app)
    end

    # Switching AID app keeps the old sheet and its whole log exactly as they
    # were, shows a fresh sheet for the new app, and writes **one** line in the
    # new sheet's log saying what happened (SPEC §8.11.8).
    #
    # Nothing is migrated. A basal rate that came off a Trio screen is not a
    # fact about Loop, and the two apps do not even agree on which settings
    # exist — Loop has no DIA at all. So the new sheet starts where every sheet
    # starts, and the old one is still there if the user goes back.
    def self.switch!(from:, to:)
      return nil if to.blank? || from.to_s == to.to_s

      sheet = find_by(aid_app: to) || create_for(to)
      note_the_switch(sheet, from)
      sheet
    end

    # Only when the old sheet had a history to explain. A sheet the user never
    # started has nothing to say about what came before it.
    def self.note_the_switch(sheet, from)
      return if from.blank?

      previous = find_by(aid_app: from)
      return unless previous&.started?

      what = "Switched from #{User::AID_LABELS.fetch(from, from)} to #{sheet.label}"
      # Back and forth in one day is one line, not a stutter.
      return if sheet.entries.on_day(Current.today)
                     .any? { it.kind == "app_switched" && it.setting_name == what }

      sheet.entries.create!(kind: "app_switched", setting_name: what,
                            changed_on: Current.today)
    end

    def tree = Tree.for(aid_app)

    def label = User::AID_LABELS.fetch(aid_app, aid_app)

    # Whether the timeline exists yet. Before this nothing is logged: the user
    # is still filling the sheet in, and a change to a value that was never
    # written down is not a change (§8.11.6).
    def started? = started_on.present?

    # The rows the app ships no default for that nobody has written down yet.
    # The first run will not let tracking start until this is empty.
    def blank_keys
      class_one = tree.class_one_rows.map(&:key)
      written = settings.where(key: class_one).where.not(state: "blank").pluck(:key)
      class_one - written
    end

    def settings_by_key = settings.index_by(&:key)

    def setting(key) = settings.find_by(key: key.to_s)
  end
end
