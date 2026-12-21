# The .berry file: everything a person wrote, set or logged, in one branded file
# that a new Diaberry can take in (SPEC §8.12).
#
# This is the format. `RECORDS` is the list of what goes in the file, in the
# order it goes, with every column the file carries and, for each column of a
# table it does not, the reason. `LEFT_OUT` is every table that is not in it.
# `test/models/berry_records_test.rb` holds both against the database itself, so
# a table or a column added without a decision here fails the suite instead of
# quietly missing from every file made after it.
module Berry
  FORMAT = 1
  FILE_NAME = "diaberry.jsonl"
  BRAND = "Diaberry .berry file, format #{FORMAT}".freeze
  MEDIA_TYPE = "application/octet-stream"

  # Rows read at a time, both ways, and the size of one restore transaction
  # (SPEC §11.3): flat memory, and a write lock that is never held for long.
  BATCH = 5_000

  TIMESTAMPS = { created_at: :time, updated_at: :time }.freeze

  # A machine row is added, never replaced: whatever is already there stays
  # (SPEC §8.12). Three of its columns are decided the same way everywhere.
  MACHINE_SKIPPED = {
    id: "a new id on arrival; nothing refers to a machine row",
    day: "filed again from the restored time zones (SPEC §3.4), never read from a file",
    created_at: "the moment it arrived",
    updated_at: "the moment it arrived"
  }.freeze

  RECORDS = [
    # The account's own details. A partial replace: the keys, the app and the
    # mode belong to the server the file lands on, not to the file (SPEC §8.12).
    Record.new(
      type: "profile", model: User, mode: :fields,
      columns: {
        name: :string, date_of_birth: :date, diagnosed_on: :date,
        units: [ :string, Glucose::Units::ALL ], clock: [ :string, Clock::ALL ],
        low_mgdl: :float, high_mgdl: :float, timezone: :string,
        count_carbs: :boolean, patterns_seen_at: :time
      },
      skipped: {
        id: "the receiving account has its own",
        aid_app: "asked again in the wizard; never taken from a file",
        source_mode: "asked again in the wizard; never taken from a file",
        webauthn_id: "a key: identifies this account's passkeys",
        recovery_nonce: "a key",
        authenticated_at: "a key: when this device last proved itself",
        setup_finished_at: "belongs to the server the file lands on",
        tour_finished_at: "belongs to the account it lands in: whether that person has seen the tour",
        created_at: "belongs to the account it lands in",
        updated_at: "belongs to the account it lands in"
      }
    ),
    # The photo, already downscaled to 512 px, so a line of base64 stays small.
    Record.new(
      type: "avatar", model: nil, mode: :attachment,
      columns: { content_type: :string, filename: :string, data: :string }
    ),
    Record.new(
      type: "zone_period", model: ZonePeriod, mode: :replace, order: :id,
      columns: {
        id: :integer, kind: [ :string, ZonePeriod::KINDS ], city: :string, zone: :string,
        starts_at: :time, start_minute: :integer, ends_at: :time, end_minute: :integer
      }.merge(TIMESTAMPS)
    ),
    Record.new(
      type: "tag", model: Tag, mode: :replace, order: :id,
      columns: { id: :integer, name: :string, position: :integer }.merge(TIMESTAMPS),
      unique: [ [ :name ] ]
    ),
    Record.new(
      type: "day_tag", model: DayTag, mode: :replace, order: :id,
      columns: { id: :integer, tag_id: :integer, day: :date }.merge(TIMESTAMPS),
      unique: [ [ :tag_id, :day ] ], references: { tag_id: "tag" }
    ),
    Record.new(
      type: "question", model: Question, mode: :replace, order: :id,
      columns: { id: :integer, text: :string, done: :boolean, position: :integer }.merge(TIMESTAMPS)
    ),
    Record.new(
      type: "appointment", model: Appointment, mode: :replace, order: :id,
      columns: {
        id: :integer, visited_on: :date, window_start: :date, window_end: :date,
        period_label: :string, stats_snapshot: :json, questions_text: :string, agreed_text: :string
      }.merge(TIMESTAMPS)
    ),
    Record.new(
      type: "report", model: Report, mode: :replace, order: :id,
      columns: {
        id: :integer, title: :string, preset: :string, sections: :json,
        period_start: :date, period_end: :date, questions_snapshot: :string
      }.merge(TIMESTAMPS)
    ),
    Record.new(
      type: "experiment", model: Experiment, mode: :replace, order: :id,
      columns: {
        id: :integer, text: :string, note: :string,
        window: [ :string, Experiment::WINDOWS.keys ], days: [ :integer, Experiment::LENGTHS.keys ],
        started_on: :date, state: [ :string, %w[running closed] ], outcome: :string,
        verdict: [ :string, Experiment::VERDICTS ], verdict_data: :json, decided_on: :date,
        source: [ :string, Experiment::SOURCES ], pattern_rule: :string,
        therapy_change_ids: :json, appointment_id: :integer, seen_at: :time, deleted_at: :time
      }.merge(TIMESTAMPS)
    ),
    Record.new(
      type: "pattern_mute", model: PatternMute, mode: :replace, order: :id,
      columns: { id: :integer, rule: :string, subject: :string, muted_until: :date }.merge(TIMESTAMPS),
      unique: [ [ :rule, :subject ] ]
    ),
    Record.new(
      type: "therapy_sheet", model: Therapy::Sheet, mode: :replace, order: :id,
      columns: {
        id: :integer, aid_app: [ :string, User::AID_APPS ], started_on: :date,
        beta_notice_closed_at: :time
      }.merge(TIMESTAMPS),
      unique: [ [ :aid_app ] ]
    ),
    Record.new(
      type: "therapy_preset", model: Therapy::Preset, mode: :replace, order: :id,
      columns: {
        id: :integer, therapy_sheet_id: :integer, kind: [ :string, Therapy::Preset::KINDS ],
        name: :string, position: :integer, draft: :boolean
      }.merge(TIMESTAMPS),
      references: { therapy_sheet_id: "therapy_sheet" }
    ),
    # `value`, `old_value` and `new_value` are text that holds JSON. They travel
    # as the exact string: read and written again, the keys would come back in
    # another order and a round trip would no longer be the same file.
    Record.new(
      type: "therapy_setting", model: Therapy::Setting, mode: :replace, order: :id,
      columns: {
        id: :integer, therapy_sheet_id: :integer, therapy_preset_id: :integer, key: :string,
        value: :string, state: [ :string, Therapy::Setting::STATES ], changed_on: :date
      }.merge(TIMESTAMPS),
      unique: [ [ :therapy_sheet_id, :key ] ],
      references: { therapy_sheet_id: "therapy_sheet", therapy_preset_id: "therapy_preset" }
    ),
    Record.new(
      type: "therapy_change", model: Therapy::Change, mode: :replace, order: :id,
      columns: {
        id: :integer, therapy_sheet_id: :integer, setting_key: :string, setting_name: :string,
        kind: [ :string, Therapy::Change::KINDS ], changed_on: :date,
        old_value: :string, new_value: :string, reason: :string,
        from_default: :boolean, count: :integer, group_name: :string
      }.merge(TIMESTAMPS),
      references: { therapy_sheet_id: "therapy_sheet" }
    ),
    Record.new(
      type: "basal_profile", model: BasalProfile, mode: :add, cursor: %i[starts_at id],
      columns: { source_uid: :string, starts_at: :time, schedule: :json, document: :json },
      skipped: MACHINE_SKIPPED.except(:day)
    ),
    Record.new(
      type: "treatment", model: Treatment, mode: :add, cursor: %i[day occurred_at id],
      columns: {
        source_uid: :string, occurred_at: :time, kind: [ :string, Treatment::KINDS ],
        insulin: :float, carbs: :float, rate: :float, duration_min: :float,
        automatic: :boolean, label: :string, percentage: :float,
        target_low: :float, target_high: :float, timeshift_min: :float,
        indefinite: :boolean, raw: :json
      },
      skipped: MACHINE_SKIPPED
    ),
    Record.new(
      type: "on_board_sample", model: OnBoardSample, mode: :add, cursor: %i[day sampled_at id],
      columns: {
        source_uid: :string, sampled_at: :time, iob: :float, basal_iob: :float,
        bolus_iob: :float, cob: :float, device: :string
      },
      skipped: MACHINE_SKIPPED
    ),
    Record.new(
      type: "reading", model: GlucoseReading, mode: :add, cursor: %i[day measured_at id],
      columns: {
        source_uid: :string, measured_at: :time, value_mgdl: :integer, trend: :string, device: :string
      },
      skipped: MACHINE_SKIPPED
    )
  ].freeze

  # Every table that is not a record, and why. A table in neither list fails
  # the suite (T20): the erase list and this one must agree on what a diary is.
  LEFT_OUT = {
    "day_stats" => "derived from the readings; rebuilt after a restore (SPEC §3.7)",
    "device_status_documents" => "a two-hour cache, not anybody's record (SPEC §3.14)",
    "devices" => "signed-in browsers: keys, not record",
    "passkeys" => "keys: the new server makes its own",
    "shares" => "follower links: never imported (SPEC §8.12)",
    "reveal_links" => "follower and setup links: never imported",
    "upload_credentials" => "the AID's password: never imported",
    "nightscout_connections" => "a Nightscout address and secret: never imported",
    "active_storage_attachments" => "the photo travels as the avatar record",
    "active_storage_blobs" => "the photo travels as the avatar record",
    "active_storage_variant_records" => "the photo travels as the avatar record",
    "schema_migrations" => "Rails' own bookkeeping",
    "ar_internal_metadata" => "Rails' own bookkeeping"
  }.freeze

  # The cache and the queue keep their tables in the same file in development
  # and test, and in files of their own in production.
  LEFT_OUT_PREFIXES = { "solid_" => "infrastructure: cache and queue, not the diary" }.freeze

  BY_TYPE = RECORDS.index_by(&:type).freeze

  class << self
    def left_out?(table)
      LEFT_OUT.key?(table) || LEFT_OUT_PREFIXES.keys.any? { table.start_with?(it) }
    end

    # The newest migration this database has run, so a later Diaberry can tell
    # what shape the columns were in when the file was made.
    def schema_version = ActiveRecord::Base.connection_pool.migration_context.current_version
  end
end
