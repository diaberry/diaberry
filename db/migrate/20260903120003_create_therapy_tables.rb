# The Therapy sheet and its timeline (SPEC §3.17–§3.20, §8.11).
#
# Four tables, and the shape answers Therapy.md §12's open question with
# **both**: the current value of every setting *and* an append-only log of
# every change. Deriving the values from the log alone would be cleaner and it
# would make the origin snapshot a required record; keeping both means every
# datum is kept, which is what later Patterns work needs to correlate a change
# with what happened after it.
#
# Nothing in here ever syncs. There is no `synced_at`, no remote id, and no
# column that could hold one.
class CreateTherapyTables < ActiveRecord::Migration[8.1]
  def change
    # One per AID app the user has ever had. Switching apps leaves the old
    # sheet and its log exactly as they were (SPEC §8.11.7), which is why this
    # is keyed on the app rather than being one row.
    create_table :therapy_sheets do |t|
      t.string :aid_app,    null: false
      # Nil until "Start tracking changes". Before that the timeline does not
      # exist and nothing is logged; after it, this is the origin entry's date.
      t.date   :started_on

      t.timestamps
    end
    add_index :therapy_sheets, :aid_app, unique: true
    add_check_constraint :therapy_sheets, "aid_app IN ('trio', 'loop', 'androidaps')",
                         name: "therapy_sheets_aid_app_is_known"

    # The user's own preset groups: Trio's Adjustments and Temp Targets, Loop's
    # Presets, AndroidAPS's Temp Target presets. Not tree rows — these are
    # objects the user built, so they are rows in a table.
    create_table :therapy_presets do |t|
      t.references :therapy_sheet, null: false, foreign_key: true
      t.string     :kind,     null: false
      t.text       :name,     null: false   # 🔒
      t.integer    :position, null: false, default: 0

      t.timestamps
    end
    add_index :therapy_presets, [ :therapy_sheet_id, :position ]
    add_check_constraint :therapy_presets,
                         "kind IN ('adjustment', 'temp_target', 'preset')",
                         name: "therapy_presets_kind_is_known"

    # The current value of every setting. One row per tree row, plus one per
    # row of every preset the user has built.
    create_table :therapy_settings do |t|
      t.references :therapy_sheet,  null: false, foreign_key: true
      t.references :therapy_preset, null: true,  foreign_key: true
      # "section/row" for a tree row, "preset:<id>/row" for a preset's.
      t.string     :key,   null: false
      # JSON 🔒 — number | boolean | string | {on:, val:} | steps[] | [lo, hi].
      # Nil while the row is blank.
      t.text       :value
      # blank: nobody has written it down · default: the app's shipped value,
      # not the user's own yet · own: the user's own number.
      t.string     :state, null: false, default: "blank"
      # The sheet's "since {date}" line. Nil until the row has a history.
      t.date       :changed_on

      t.timestamps
    end
    add_index :therapy_settings, [ :therapy_sheet_id, :key ], unique: true
    add_check_constraint :therapy_settings, "state IN ('blank', 'default', 'own')",
                         name: "therapy_settings_state_is_known"

    # The timeline, which is the actual product. Append-only apart from editing
    # an entry's reason or date, and deleting one — which removes the history
    # line and leaves the sheet's value exactly as it is (SPEC §8.11.5).
    create_table :therapy_changes do |t|
      t.references :therapy_sheet, null: false, foreign_key: true
      # Denormalised on purpose: the log has to survive a row being renamed or
      # dropped from the tree, and a preset being removed.
      t.string     :setting_key
      t.text       :setting_name          # 🔒
      t.string     :kind,   null: false
      t.date       :changed_on, null: false
      # JSON 🔒, the same shapes as `therapy_settings.value`. The delta and the
      # per-segment lines are computed from these at render time and never
      # stored, so a unit change or a copy fix applies to old entries too.
      t.text       :old_value
      t.text       :new_value
      t.text       :reason                # 🔒
      # kept_defaults only: how many rows it covered.
      t.integer    :count

      t.timestamps
    end
    add_index :therapy_changes, [ :therapy_sheet_id, :changed_on ]
    add_check_constraint :therapy_changes,
                         "kind IN ('change', 'written_down', 'origin', 'kept_defaults', " \
                         "'app_switched')",
                         name: "therapy_changes_kind_is_known"
  end
end
