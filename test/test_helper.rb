ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "webmock/minitest"
require "webauthn/fake_client"
require "zip"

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

    # Where `Account.erase!` looks for the snapshots and archives it deletes
    # (SPEC §6.5). The test environment already points them away from
    # `storage/`; a test that wants files to delete points them at a directory
    # of its own, and never at the real one.
    def with_copies_in(snapshots:, backups:)
      copies = Rails.configuration.x.copies
      was = [ copies.snapshots_dir, copies.backups_dir ]
      copies.snapshots_dir = snapshots
      copies.backups_dir = backups
      yield
    ensure
      copies.snapshots_dir, copies.backups_dir = was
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

    # The .berry download (SPEC §8.12). Posts it with a fresh passkey proof and
    # returns its lines parsed, read with Zlib and JSON alone: a test judges
    # the file the way `gunzip -c` would show it, not through the writer.
    def berry_export
      post berry_export_path, params: { credential: passkey_proof }
      berry_lines(response.body)
    end

    # The records of one type, in the order the file has them.
    def berry_records(type, lines = berry_export) = lines.select { it["t"] == type }

    def berry_text(body)
      Zlib::GzipReader.wrap(StringIO.new(body.b), external_encoding: Encoding::UTF_8, &:read)
    end

    def berry_lines(body) = berry_text(body).each_line.map { JSON.parse(it) }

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
