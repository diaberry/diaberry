# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_21_120100) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "appointments", force: :cascade do |t|
    t.text "agreed_text"
    t.datetime "created_at", null: false
    t.string "period_label"
    t.text "questions_text"
    t.json "stats_snapshot"
    t.datetime "updated_at", null: false
    t.date "visited_on", null: false
    t.date "window_end"
    t.date "window_start"
    t.index ["visited_on"], name: "index_appointments_on_visited_on"
  end

  create_table "basal_profiles", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "document"
    t.json "schedule", null: false
    t.string "source_uid", null: false
    t.datetime "starts_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_uid"], name: "index_basal_profiles_on_source_uid", unique: true
    t.index ["starts_at"], name: "index_basal_profiles_on_starts_at"
    t.index ["updated_at"], name: "index_basal_profiles_on_updated_at"
  end

  create_table "day_stats", force: :cascade do |t|
    t.float "auto_pct"
    t.float "avg_mgdl"
    t.float "basal_units", default: 0.0, null: false
    t.float "bolus_units", default: 0.0, null: false
    t.float "carbs_g", default: 0.0, null: false
    t.datetime "created_at", null: false
    t.date "day", null: false
    t.integer "expected_count", default: 288, null: false
    t.integer "gap_minutes", default: 0, null: false
    t.json "hourly"
    t.integer "max_mgdl"
    t.integer "min_mgdl"
    t.float "pct_high", default: 0.0, null: false
    t.float "pct_low", default: 0.0, null: false
    t.float "pct_target", default: 0.0, null: false
    t.float "pct_vhigh", default: 0.0, null: false
    t.float "pct_vlow", default: 0.0, null: false
    t.float "range_high_mgdl", null: false
    t.float "range_low_mgdl", null: false
    t.integer "readings_count", default: 0, null: false
    t.float "sd_mgdl"
    t.float "sensor_pct", default: 0.0, null: false
    t.datetime "updated_at", null: false
    t.index ["day"], name: "index_day_stats_on_day", unique: true
  end

  create_table "day_tags", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "day", null: false
    t.integer "tag_id", null: false
    t.datetime "updated_at", null: false
    t.index ["day"], name: "index_day_tags_on_day"
    t.index ["tag_id", "day"], name: "index_day_tags_on_tag_id_and_day", unique: true
  end

  create_table "device_status_documents", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "device"
    t.text "document", null: false
    t.datetime "recorded_at", null: false
    t.string "source_uid", null: false
    t.datetime "updated_at", null: false
    t.index ["recorded_at"], name: "index_device_status_documents_on_recorded_at"
    t.index ["source_uid"], name: "index_device_status_documents_on_source_uid", unique: true
    t.index ["updated_at"], name: "index_device_status_documents_on_updated_at"
  end

  create_table "devices", force: :cascade do |t|
    t.datetime "authenticated_at", null: false
    t.string "browser"
    t.datetime "created_at", null: false
    t.text "ip_address"
    t.datetime "last_seen_at", null: false
    t.string "name", null: false
    t.integer "passkey_id"
    t.string "token", null: false
    t.datetime "updated_at", null: false
    t.text "user_agent"
    t.integer "user_id", null: false
    t.index ["last_seen_at"], name: "index_devices_on_last_seen_at"
    t.index ["passkey_id"], name: "index_devices_on_passkey_id"
    t.index ["token"], name: "index_devices_on_token", unique: true
    t.index ["user_id"], name: "index_devices_on_user_id"
  end

  create_table "experiments", force: :cascade do |t|
    t.integer "appointment_id"
    t.datetime "created_at", null: false
    t.integer "days", null: false
    t.date "decided_on"
    t.datetime "deleted_at"
    t.text "note"
    t.string "outcome"
    t.string "pattern_rule"
    t.datetime "seen_at"
    t.string "source", default: "manual", null: false
    t.date "started_on", null: false
    t.string "state", default: "running", null: false
    t.text "text", null: false
    t.json "therapy_change_ids"
    t.datetime "updated_at", null: false
    t.string "verdict"
    t.json "verdict_data"
    t.string "window", null: false
    t.index ["deleted_at"], name: "index_experiments_on_deleted_at"
    t.index ["state", "started_on"], name: "index_experiments_on_state_and_started_on"
    t.index ["state", "verdict", "seen_at"], name: "index_experiments_on_state_and_verdict_and_seen_at"
    t.check_constraint "days IN (7, 14, 30, 90)", name: "experiments_days_is_a_run_length"
    t.check_constraint "state IN ('running', 'closed')", name: "experiments_state_is_known"
    t.check_constraint "window IN ('all', 'mornings', 'afternoons', 'evenings', 'nights')", name: "experiments_window_is_known"
  end

  create_table "glucose_readings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "day", null: false
    t.string "device"
    t.datetime "measured_at", null: false
    t.string "source_uid", null: false
    t.string "trend"
    t.datetime "updated_at", null: false
    t.integer "value_mgdl", null: false
    t.index ["day", "measured_at"], name: "index_glucose_readings_on_day_and_measured_at"
    t.index ["measured_at"], name: "index_glucose_readings_on_measured_at"
    t.index ["source_uid"], name: "index_glucose_readings_on_source_uid", unique: true
    t.index ["updated_at"], name: "index_glucose_readings_on_updated_at"
  end

  create_table "nightscout_connections", force: :cascade do |t|
    t.text "api_secret"
    t.string "auth_kind"
    t.json "backfill_span"
    t.json "capabilities"
    t.integer "consecutive_failures", default: 0, null: false
    t.datetime "created_at", null: false
    t.boolean "empty_source", default: false, null: false
    t.boolean "forget_after_import", default: false, null: false
    t.datetime "last_checked_at"
    t.string "last_error"
    t.datetime "last_synced_at"
    t.datetime "oldest_data_at"
    t.datetime "on_board_synced_at"
    t.datetime "read_until"
    t.string "status", default: "unverified", null: false
    t.string "timezone"
    t.datetime "updated_at", null: false
    t.text "url"
    t.integer "user_id", null: false
    t.index ["user_id"], name: "index_nightscout_connections_on_user_id", unique: true
  end

  create_table "on_board_samples", force: :cascade do |t|
    t.float "basal_iob"
    t.float "bolus_iob"
    t.float "cob"
    t.datetime "created_at", null: false
    t.date "day", null: false
    t.string "device"
    t.float "iob", null: false
    t.datetime "sampled_at", null: false
    t.string "source_uid", null: false
    t.datetime "updated_at", null: false
    t.index ["day", "sampled_at"], name: "index_on_board_samples_on_day_and_sampled_at"
    t.index ["source_uid"], name: "index_on_board_samples_on_source_uid", unique: true
    t.index ["updated_at"], name: "index_on_board_samples_on_updated_at"
  end

  create_table "passkeys", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "external_id", null: false
    t.datetime "last_used_at"
    t.string "nickname"
    t.string "public_key", null: false
    t.integer "sign_count", default: 0, null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["external_id"], name: "index_passkeys_on_external_id", unique: true
    t.index ["user_id"], name: "index_passkeys_on_user_id"
  end

  create_table "pattern_mutes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "muted_until", null: false
    t.string "rule", null: false
    t.string "subject", default: "", null: false
    t.datetime "updated_at", null: false
    t.index ["rule", "subject"], name: "index_pattern_mutes_on_rule_and_subject", unique: true
  end

  create_table "questions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "done", default: false, null: false
    t.integer "position", default: 0, null: false
    t.text "text", null: false
    t.datetime "updated_at", null: false
  end

  create_table "reports", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "period_end", null: false
    t.date "period_start", null: false
    t.string "preset", default: "custom", null: false
    t.text "questions_snapshot"
    t.json "sections", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
  end

  create_table "reveal_links", force: :cascade do |t|
    t.string "app_label"
    t.string "browser_key_digest"
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.string "kind", null: false
    t.datetime "revealed_at"
    t.text "secret"
    t.integer "share_id"
    t.text "token"
    t.string "token_digest", null: false
    t.datetime "updated_at", null: false
    t.index ["share_id"], name: "index_reveal_links_on_share_id"
    t.index ["token_digest"], name: "index_reveal_links_on_token_digest", unique: true
    t.check_constraint "kind IN ('invite', 'share_setup', 'upload_setup')", name: "reveal_links_kind_is_known"
  end

  create_table "shares", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "first_fetched_at"
    t.string "icon"
    t.string "kind", null: false
    t.datetime "last_fetched_at"
    t.text "name", null: false
    t.text "token", null: false
    t.string "token_digest", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_shares_on_token_digest", unique: true
    t.check_constraint "icon IS NULL OR icon IN ('display', 'phone', 'watch', 'tablet')", name: "shares_icon_is_known"
    t.check_constraint "kind IN ('person', 'device')", name: "shares_kind_is_known"
  end

  create_table "tags", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index "LOWER(name)", name: "index_tags_on_lower_name", unique: true
  end

  create_table "therapy_changes", force: :cascade do |t|
    t.date "changed_on", null: false
    t.integer "count"
    t.datetime "created_at", null: false
    t.boolean "from_default"
    t.string "kind", null: false
    t.text "new_value"
    t.text "old_value"
    t.text "reason"
    t.string "setting_key"
    t.text "setting_name"
    t.integer "therapy_sheet_id", null: false
    t.datetime "updated_at", null: false
    t.text "group_name"
    t.index ["therapy_sheet_id", "changed_on"], name: "index_therapy_changes_on_therapy_sheet_id_and_changed_on"
    t.index ["therapy_sheet_id"], name: "index_therapy_changes_on_therapy_sheet_id"
    t.check_constraint "kind IN ('change', 'written_down', 'origin', 'kept_defaults', 'app_switched', 'preset_added', 'preset_removed')", name: "therapy_changes_kind_is_known"
  end

  create_table "therapy_presets", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.text "name", null: false
    t.integer "position", default: 0, null: false
    t.integer "therapy_sheet_id", null: false
    t.datetime "updated_at", null: false
    t.boolean "draft", default: false, null: false
    t.index ["therapy_sheet_id", "position"], name: "index_therapy_presets_on_therapy_sheet_id_and_position"
    t.index ["therapy_sheet_id"], name: "index_therapy_presets_on_therapy_sheet_id"
    t.check_constraint "kind IN ('adjustment', 'temp_target', 'preset')", name: "therapy_presets_kind_is_known"
  end

  create_table "therapy_settings", force: :cascade do |t|
    t.date "changed_on"
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.string "state", default: "blank", null: false
    t.integer "therapy_preset_id"
    t.integer "therapy_sheet_id", null: false
    t.datetime "updated_at", null: false
    t.text "value"
    t.index ["therapy_preset_id"], name: "index_therapy_settings_on_therapy_preset_id"
    t.index ["therapy_sheet_id", "key"], name: "index_therapy_settings_on_therapy_sheet_id_and_key", unique: true
    t.index ["therapy_sheet_id"], name: "index_therapy_settings_on_therapy_sheet_id"
    t.check_constraint "state IN ('blank', 'default', 'own')", name: "therapy_settings_state_is_known"
  end

  create_table "therapy_sheets", force: :cascade do |t|
    t.string "aid_app", null: false
    t.datetime "beta_notice_closed_at"
    t.datetime "created_at", null: false
    t.date "started_on"
    t.datetime "updated_at", null: false
    t.index ["aid_app"], name: "index_therapy_sheets_on_aid_app", unique: true
    t.check_constraint "aid_app IN ('trio', 'loop', 'androidaps')", name: "therapy_sheets_aid_app_is_known"
  end

  create_table "treatments", force: :cascade do |t|
    t.boolean "automatic", default: false, null: false
    t.float "carbs"
    t.datetime "created_at", null: false
    t.date "day", null: false
    t.float "duration_min"
    t.boolean "indefinite", default: false, null: false
    t.float "insulin"
    t.string "kind", null: false
    t.string "label"
    t.datetime "occurred_at", null: false
    t.float "percentage"
    t.float "rate"
    t.json "raw"
    t.string "source_uid", null: false
    t.float "target_high"
    t.float "target_low"
    t.float "timeshift_min"
    t.datetime "updated_at", null: false
    t.index ["day", "occurred_at"], name: "index_treatments_on_day_and_occurred_at"
    t.index ["source_uid"], name: "index_treatments_on_source_uid", unique: true
    t.index ["updated_at"], name: "index_treatments_on_updated_at"
    t.check_constraint "kind IN ('bolus', 'smb', 'carbs', 'temp_basal', 'profile_basal', 'note', 'temp_target', 'override', 'profile_switch', 'site_change', 'sensor_start', 'other')", name: "treatments_kind_is_known"
  end

  create_table "upload_credentials", force: :cascade do |t|
    t.datetime "claimed_at"
    t.datetime "created_at", null: false
    t.datetime "last_refused_at"
    t.datetime "last_upload_at"
    t.string "last_upload_device"
    t.datetime "rotated_at"
    t.text "sha1_form_digest", null: false
    t.text "sha512_form_digest", null: false
    t.datetime "updated_at", null: false
  end

  create_table "users", force: :cascade do |t|
    t.string "aid_app"
    t.datetime "authenticated_at"
    t.string "clock", default: "12h", null: false
    t.boolean "count_carbs"
    t.datetime "created_at", null: false
    t.text "date_of_birth"
    t.text "diagnosed_on"
    t.float "high_mgdl", default: 180.0, null: false
    t.float "low_mgdl", default: 70.0, null: false
    t.text "name"
    t.datetime "patterns_seen_at"
    t.string "recovery_nonce"
    t.datetime "setup_finished_at"
    t.string "source_mode", default: "sidecar", null: false
    t.string "timezone", default: "UTC", null: false
    t.datetime "tour_finished_at"
    t.string "units", default: "mmol", null: false
    t.datetime "updated_at", null: false
    t.string "webauthn_id", null: false
    t.index ["webauthn_id"], name: "index_users_on_webauthn_id", unique: true
    t.check_constraint "aid_app IS NULL OR aid_app IN ('trio', 'loop', 'androidaps', 'other')", name: "users_aid_app_is_known"
    t.check_constraint "clock IN ('12h', '24h')", name: "users_clock_is_known"
    t.check_constraint "source_mode IN ('default', 'sidecar')", name: "users_source_mode_is_known"
  end

  create_table "zone_periods", force: :cascade do |t|
    t.string "city", null: false
    t.datetime "created_at", null: false
    t.integer "end_minute"
    t.datetime "ends_at"
    t.string "kind", null: false
    t.integer "start_minute"
    t.datetime "starts_at"
    t.datetime "updated_at", null: false
    t.string "zone", null: false
    t.check_constraint "kind IN ('home', 'trip')", name: "zone_periods_kind_is_known"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "day_tags", "tags"
  add_foreign_key "devices", "passkeys", on_delete: :cascade
  add_foreign_key "devices", "users"
  add_foreign_key "nightscout_connections", "users"
  add_foreign_key "passkeys", "users"
  add_foreign_key "reveal_links", "shares", on_delete: :cascade
  add_foreign_key "therapy_changes", "therapy_sheets"
  add_foreign_key "therapy_presets", "therapy_sheets"
  add_foreign_key "therapy_settings", "therapy_presets"
  add_foreign_key "therapy_settings", "therapy_sheets"
end
