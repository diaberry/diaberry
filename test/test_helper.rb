ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "webmock/minitest"
require "webauthn/fake_client"
require "zip"
require_relative "support/age_archives"

# The ceremonies ask for user verification and the server checks it (SPEC §6.1),
# so the fake authenticator is one that verifies, as every real one that answers
# a `required` request does. The gem's own default is the opposite, which would
# make every test below it a test of an authenticator Diaberry refuses. A test
# about a refusal says `user_verified: false`.
WebAuthn::FakeClient.prepend(Module.new do
  def create(**options) = super(**{ user_verified: true }.merge(options))
  def get(**options) = super(**{ user_verified: true }.merge(options))
end)

# Diaberry never talks to the outside world in tests. Nightscout is stubbed
# per test; anything unstubbed is a bug worth failing on.
WebMock.disable_net_connect!(allow_localhost: true)

# The header's loop light, and the low-glucose line under it, ask
# glucose_readings for its newest row on every page (SPEC §7.2, §11.2). Both are
# served by the measured_at index and stop after one row, so they cost the same
# with five years of data as with five days - the PERF budgets are what hold
# that. The tests that guard "a multi-day screen reads day_stats, not raw
# readings" exclude these two queries and nothing else.
HEADER_FRESHNESS_QUERIES = Regexp.union(
  /SELECT MAX\("glucose_readings"\."measured_at"\)/,
  /ORDER BY "glucose_readings"\."measured_at" DESC LIMIT/
)

module ActiveSupport
  class TestCase
    parallelize(workers: :number_of_processors)

    fixtures :all

    # The cache carries rate-limit counters and backfill progress; tests must
    # not inherit either from the test before.
    setup { Rails.cache.clear }

    # A client that retries pauses between tries (Nightscout::Client::RETRY_PAUSES:
    # two seconds, then six). Nothing in the suite may really wait, so the pause
    # is recorded instead and a test reads what was asked for.
    setup { Nightscout::Client.pause = ->(seconds) { retry_pauses_taken << seconds } }

    def retry_pauses_taken = (@retry_pauses_taken ||= [])

    # The one account, built the way onboarding builds it.
    def create_user(**overrides)
      User.create!({
        name: "Mia Molvik",
        date_of_birth: Date.new(2001, 3, 14),
        diagnosed_on: Date.new(2025, 8, 12),
        units: "mmol",
        low_mgdl: 70.0,
        high_mgdl: 180.0,
        timezone: "Europe/Oslo"
      }.merge(overrides))
    end

    # The .berry's readers and writers are tested on the same small diary: one
    # of every record, with ids and instants fixed so a golden file can be.
    # One of everything the file carries, with ids and instants fixed so the
    # golden file can be, and a few things that must never be in it.
    def build_a_small_diary
      at = Time.utc(2026, 9, 1, 8, 30, 15, 123_456)
      stamps = { created_at: at, updated_at: at }

      user = create_user(
        name: "Mia Molvik", date_of_birth: Date.new(2001, 3, 14), diagnosed_on: Date.new(2015, 1, 1),
        units: "mmol", clock: "24h", low_mgdl: 70.0, high_mgdl: 180.0, timezone: "Europe/Oslo",
        patterns_seen_at: Time.utc(2026, 9, 2, 6, 0, 0, 500_000), count_carbs: true,
        aid_app: "trio", source_mode: "default"
      )
      Current.user = user
      user.passkeys.create!(external_id: "cred-1", public_key: "key", nickname: "Test device")
      png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==".unpack1("m")
      user.avatar.attach(io: StringIO.new(png), filename: "mia.png", content_type: "image/png")

      ZonePeriod.delete_all
      ZonePeriod.create!(id: 1, kind: "home", city: "Oslo", zone: "Europe/Oslo", **stamps)
      ZonePeriod.create!(id: 2, kind: "trip", city: "Tokyo", zone: "Asia/Tokyo",
                         starts_at: Time.utc(2026, 8, 11, 15), ends_at: Time.utc(2026, 8, 16, 15),
                         start_minute: 0, end_minute: 1200, **stamps)

      sick = Tag.create!(id: 1, name: "Sick", position: 1, **stamps)
      DayTag.create!(id: 1, tag: sick, day: Date.new(2026, 8, 3), **stamps)
      Question.create!(id: 1, text: "Ask about the night lows", done: false, position: 1, **stamps)
      Appointment.create!(id: 1, visited_on: Date.new(2026, 9, 15), window_start: Date.new(2026, 9, 1),
                          window_end: Date.new(2026, 9, 14), period_label: "Last 2 weeks",
                          stats_snapshot: { "version" => 2, "tir" => { "target" => 74 } },
                          questions_text: "Night lows", agreed_text: "Trying a lower basal", **stamps)
      Report.create!(id: 1, title: "Clinic visit summary", preset: "clinic", sections: Report::PRESETS["clinic"],
                     period_start: Date.new(2026, 9, 1), period_end: Date.new(2026, 9, 14),
                     questions_snapshot: '[{"text":"Night lows","done":false}]', **stamps)
      Experiment.create!(id: 1, text: "Split the dinner bolus", note: "Evenings run high", window: "evenings",
                         days: 14, started_on: Date.new(2026, 9, 30), state: "running", source: "manual",
                         therapy_change_ids: [ 1 ], appointment_id: 1, **stamps)

      PatternMute.create!(id: 1, rule: "night_lows", subject: "", muted_until: Date.new(2026, 12, 1), **stamps)

      sheet = Therapy::Sheet.create!(id: 1, aid_app: "trio", started_on: Date.new(2026, 8, 1), **stamps)
      preset = Therapy::Preset.create!(id: 1, sheet: sheet, kind: "adjustment", name: "Sleep", position: 0, **stamps)
      Therapy::Setting.create!(id: 1, sheet: sheet, key: "algo/dia", value: '{"val":3,"on":true}',
                               state: "own", changed_on: Date.new(2026, 8, 1), **stamps)
      Therapy::Setting.create!(id: 2, sheet: sheet, preset: preset, key: "preset:1/target", value: "5.5",
                               state: "default", **stamps)
      Therapy::Change.create!(id: 1, sheet: sheet, setting_key: "algo/dia", setting_name: "Duration of Insulin Action",
                              kind: "change", changed_on: Date.new(2026, 8, 20), old_value: "6", new_value: "7",
                              reason: "Fiasp tail felt longer", **stamps)
      # A line about one of the preset's rows carries the preset's name with it.
      Therapy::Change.create!(id: 2, sheet: sheet, setting_key: "preset:1/target", setting_name: "Override Target",
                              group_name: "Override · Sleep", kind: "change", changed_on: Date.new(2026, 8, 25),
                              old_value: "5.5", new_value: "6", **stamps)

      BasalProfile.create!(starts_at: Time.utc(2026, 7, 30, 22), source_uid: "profile-1",
                           schedule: [ { "minutes" => 0, "rate" => 0.75 } ],
                           document: { "store" => { "Default" => { "dia" => 6 } } })
      Treatment.import([ { occurred_at: Time.utc(2026, 9, 29, 7, 45, 10, 250_000), day: Date.new(2026, 9, 29),
                           kind: "bolus", insulin: 4.5, carbs: 40.0, label: "Meal Bolus", automatic: false,
                           source_uid: "tr-1", raw: { "eventType" => "Meal Bolus", "enteredBy" => "Café" } } ])
      OnBoardSample.import([ { sampled_at: Time.utc(2026, 9, 29, 7, 50), day: Date.new(2026, 9, 29), iob: -0.412,
                               basal_iob: -0.688, bolus_iob: 0.276, cob: 0.0, device: "Trio", source_uid: "ds-1" } ])
      GlucoseReading.import([
        { measured_at: Time.utc(2026, 9, 28, 22), value_mgdl: 118, trend: "Flat", source_uid: "sgv-1", day: Date.new(2026, 9, 29) },
        { measured_at: Time.utc(2026, 9, 29, 7, 55), value_mgdl: 146, trend: nil, source_uid: "sgv-2", day: Date.new(2026, 9, 29) }
      ])

      # What must never be in a file.
      user.create_nightscout_connection!(url: "https://mia-cgm.example.com", api_secret: "hunter2secret", status: "ok")
      Share.mint!(name: "Mum", kind: "person")
      user
    end

    # The account and everything in it gone, as `Account.erase!` leaves it, with
    # the copies it would remove on the volume sandboxed so that a test never
    # touches the real ones.
    def erase_everything
      Dir.mktmpdir do |dir|
        with_copies_in(snapshots: Pathname(dir).join("snapshots"), backups: Pathname(dir).join("backups"),
                       database: Pathname(dir).join("storage")) { Account.erase! }
      end
    end

    # What the writer makes of the current diary, as the lines it writes.
    def written_berry_lines(user = User.sole_user, now: Time.current)
      io = StringIO.new
      Berry::Writer.new(user: user, io: io, now: now).write
      Zlib::GzipReader.wrap(StringIO.new(io.string), external_encoding: Encoding::UTF_8, &:read).each_line.map { ::JSON.parse(it) }
    end

    # A file for the reader to be handed: each line a Hash (written as JSON) or
    # the raw text of one, wrapped in as many gzip layers as asked for, none
    # meaning the text as it is.
    def berry_source(lines, layers: 1)
      text = lines.map { it.is_a?(String) ? it : ::JSON.generate(it) }.join("\n") + "\n"
      layers.times { text = Zlib.gzip(text) }
      StringIO.new(text)
    end


    def with_user(**overrides)
      user = User.sole_user || create_user(**overrides)
      Current.user = user
      user
    end

    # One row of every model there is, so a test about erasing can ask whether
    # anything was left, and a model added later without a row here fails the
    # test that asks (`Account.erase!`, SPEC §6.5). Returns the user.
    def seed_one_of_everything
      user = create_user(aid_app: "trio", source_mode: "default")
      Current.user = user
      today = Current.today
      midnight = today.in_time_zone(user.timezone)

      tag = Tag.create!(name: "Sick")
      DayTag.create!(tag: tag, day: today)
      GlucoseReading.import([ { measured_at: midnight + 8.hours, value_mgdl: 120,
                                source_uid: "erase-r1", day: today } ])
      Treatment.import([ { occurred_at: midnight + 8.hours, day: today, kind: "bolus",
                           insulin: 2.0, source_uid: "erase-t1" } ])
      OnBoardSample.import([ { sampled_at: midnight + 8.hours, day: today, iob: 1.0,
                               device: "Trio", source_uid: "erase-ds1" } ])
      DayStat.recompute(today, user: user)
      DeviceStatusDocument.create!(recorded_at: 1.minute.ago, source_uid: "erase-doc",
                                   document: { "device" => "Trio" })
      BasalProfile.create!(starts_at: midnight - 30.days, source_uid: "erase-p1",
                           schedule: [ { "minutes" => 0, "rate" => 0.8 } ])

      Question.create!(text: "Ask about the night lows")
      appointment = Appointment.create!(visited_on: today, questions_text: "Asked", agreed_text: "Agreed")
      Report.create!(title: "Clinic", preset: "clinic", sections: Report::PRESETS["clinic"],
                     period_start: today - 13, period_end: today, questions_snapshot: "Asked")

      Experiment.create!(text: "A walk after dinner", window: "evenings", days: 14,
                         started_on: today, source: "manual", appointment_id: appointment.id)
      PatternMute.ignore!("night_lows")
      Diaberry::SyntheticTherapy.fill("trio")

      passkey = user.passkeys.create!(external_id: "erase-passkey", public_key: "key",
                                      nickname: "Test device")
      Device.open!(user: user, passkey: passkey,
                   request: ActionDispatch::Request.new("HTTP_USER_AGENT" => "Mozilla/5.0 (Macintosh)",
                                                        "REMOTE_ADDR" => "127.0.0.1"))
      user.create_nightscout_connection!(url: "https://erase.example.com", api_secret: "secret")

      Share.mint!(name: "Mum", kind: "person")
      device_share, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
      RevealLink.mint!(kind: "share_setup", share: device_share)
      UploadCredential.mint!(claimed: true)
      user
    end

    # Freeze "today" so window labels and partial-day logic are testable.
    def travel_to_reference_day(&block)
      travel_to Time.utc(2026, 8, 19, 15, 30), &block
    end

    # Where `Account.erase!` looks for the snapshots, archives and set-aside
    # diaries it deletes (SPEC §6.5). The test environment already points them
    # away from `storage/`; a test that wants files to delete points them at a
    # directory of its own, and never at the real one. `database` is the
    # directory a restore leaves the diary it replaced in, and keeps the test
    # environment's own when a test has nothing to put there.
    def with_copies_in(snapshots:, backups:, database: nil)
      copies = Rails.configuration.x.copies
      was = [ copies.snapshots_dir, copies.backups_dir, copies.database_dir ]
      copies.snapshots_dir = snapshots
      copies.backups_dir = backups
      copies.database_dir = database if database
      yield
    ensure
      copies.snapshots_dir, copies.backups_dir, copies.database_dir = was
    end

    # Rake tasks read ENV; tests must put back whatever was there before.
    def with_env(values)
      previous = values.keys.index_with { ENV[it] }
      values.each { |key, value| ENV[key] = value }
      yield
    ensure
      previous.each { |key, value| ENV[key] = value }
    end
  end
end

module ActionDispatch
  class IntegrationTest
    # Everything here drives the real WebAuthn ceremonies through
    # webauthn-ruby's fake authenticator. The app has no test-only sign-in
    # route, so there is no back door to keep out of production.
    def fake_authenticator
      @fake_authenticator ||= WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    end

    # Walks the wizard and finishes it with a passkey; leaves you signed in.
    # Walks the wizard and finishes it with a passkey. `mode:` picks the path:
    # `sidecar` reads a Nightscout, `default` is the app uploading to us.
    def onboard!(name: "Mia Molvik", mode: "sidecar", steps: {})
      patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
      if mode == "default"
        patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: "trio" } }
      else
        patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
      end

      patch onboarding_path(step: "name"), params: { onboarding: { name: name } }
      steps.each { |step, fields| patch onboarding_path(step: step), params: { onboarding: fields } }

      patch onboarding_path(step: "account"),
            params: { action_name: "create", credential: created_credential.to_json,
                      onboarding: { timezone: "Europe/Oslo" } }
      User.sole_user
    end

    # A user that already exists, plus a passkey the fake authenticator can use.
    def create_user_with_passkey(**overrides)
      user = create_user(**overrides)
      credential = WebAuthn::Credential.from_create(raw_creation_credential)
      user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                            sign_count: credential.sign_count, nickname: "Test device")
      user
    end

    # The real sign-in ceremony: options, then a signed assertion. `on:` takes
    # another integration session, which is another cookie jar — the only way to
    # test two devices signed in at once, and the same passkey can sign both in
    # because a synced passkey really is one credential on two machines
    # (SPEC §6.1).
    def sign_in_with_passkey(on: integration_session, headers: {})
      on.post options_session_path, headers: headers
      credential = fake_authenticator.get(challenge: on.response.parsed_body["challenge"])
      on.post session_path, params: { credential: credential.to_json }, headers: headers
    end

    # One fresh assertion, for the actions that need the device in your hand as
    # well as a session: the archive, removing a passkey, erasing the account
    # (SPEC §6.1). Call it immediately before the request it signs — it uses the
    # options endpoint, which stashes the challenge in the session.
    def passkey_proof
      post options_session_path
      fake_authenticator.get(challenge: response.parsed_body["challenge"]).to_json
    end

    # The CSV download is a zip of spreadsheets (SPEC §8.8.6). Posts it with a
    # fresh passkey proof and returns the text of one file inside, so a test can
    # keep asking about the file it cares about. The response is left in place
    # for the assertions on its headers.
    def csv_export(file = "readings.csv", span: "14")
      post csv_export_path(span: span), params: { credential: passkey_proof }
      zip_entries(response.body).fetch(file)
    end

    # Every file in a zip, by name and in the order the archive lists them,
    # read from its central directory the way a person's unzip does. Nothing
    # here knows zip_kit, so what it writes is judged by an independent reader.
    def zip_entries(archive)
      files = nil
      Zip::File.open_buffer(StringIO.new(archive.b)) do |zip|
        files = zip.entries.to_h { [ it.name, zip.read(it).force_encoding(Encoding::UTF_8) ] }
      end
      files
    end

    # What a person types to lock a backup (SPEC §8.12.7).
    BERRY_PASSWORD = "a sensible password for the tests".freeze

    def lock_params(password = BERRY_PASSWORD) = { lock: { password: password, password_confirmation: password } }

    # The .berry download (SPEC §8.12, §8.12.7). Posts it with a fresh passkey proof
    # and the password it is locked with, and returns the file as it is once it is
    # opened: the gzip a .berry always was. It needs the real age, which opens what
    # age made, and skips where there is none. The response is left in place for the
    # assertions on its headers.
    def berry_download(password: BERRY_PASSWORD, **path_params)
      skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?

      post berry_export_path(**path_params), params: { credential: passkey_proof }.merge(lock_params(password))
      assert_response :success
      open_locked_berry(response.body, password)
    end

    # What age made, opened with the one age anyone has.
    def open_locked_berry(body, password = BERRY_PASSWORD)
      Tempfile.create("downloaded", binmode: true) do |file|
        file.write(body)
        file.flush
        Berry::Lock.unlock(file.path, password: password, &:read)
      end
    end

    # The whole of it, parsed, read with Zlib and JSON alone: a test judges the
    # file the way `age -d` and `gunzip -c` would show it, not through the writer.
    def berry_export = berry_lines(berry_download)

    # The records of one type, in the order the file has them.
    def berry_records(type, lines = berry_export) = lines.select { it["t"] == type }

    def berry_text(body)
      Zlib::GzipReader.wrap(StringIO.new(body.b), external_encoding: Encoding::UTF_8, &:read)
    end

    def berry_lines(body) = berry_text(body).each_line.map { ::JSON.parse(it) }

    def sign_in_as(user)
      create_passkey_for(user) if user.passkeys.none?
      sign_in_with_passkey
    end

    private

    def created_credential
      post options_passkeys_path
      fake_authenticator.create(challenge: response.parsed_body["challenge"])
    end

    def raw_creation_credential
      challenge = WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge
      fake_authenticator.create(challenge: challenge)
    end

    def create_passkey_for(user)
      credential = WebAuthn::Credential.from_create(raw_creation_credential)
      user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                            sign_count: credential.sign_count, nickname: "Test device")
    end
  end
end
