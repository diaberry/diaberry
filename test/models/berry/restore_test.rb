require "test_helper"

# Moving house (SPEC §8.12.5). The strongest test is the first one: make a file,
# erase the account, make a new one, take the file in, make a file again, and
# the two files are the same file.
class Berry::RestoreTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  MADE = Time.utc(2026, 9, 30, 12)

  # A new Diaberry, made the way onboarding makes one, that is nothing like the
  # one the file came from: another name, unit, range, zone and app.
  def a_new_account(**overrides)
    user = create_user(**{ name: "Newcomer Nilsen", units: "mgdl", clock: "12h", low_mgdl: 80.0, high_mgdl: 160.0,
                         timezone: "America/New_York", aid_app: "loop", source_mode: "default",
                         date_of_birth: Date.new(1990, 1, 1), setup_finished_at: Time.utc(2026, 9, 30, 8) }.merge(overrides))
    Current.user = user
    Tag.seed_library!
    user
  end

  def export(user = User.sole_user) = written_berry_lines(user, now: MADE)

  def restore(lines, user: User.sole_user, **options) = Berry::Restore.new(berry_source(lines), user: user, **options).run

  def table_counts
    connection = ActiveRecord::Base.connection
    connection.tables.to_h { [ it, connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(it)}") ] }
  end

  # More than a batch of every kind of machine row, over several days and two
  # weeks' worth of zones, so the chunks have edges to fall on.
  def add_volume(days: 5, per_day: 300)
    user = User.sole_user
    zones = Zones::Timeline.for(user)
    (0...days).each do |offset|
      date = Date.new(2026, 9, 20) + offset
      midnight = date.in_time_zone("UTC")
      readings = Array.new(per_day) do |i|
        at = midnight + (i * 288).seconds
        { measured_at: at, value_mgdl: 90 + (i * 7) % 110, trend: (i.even? ? "Flat" : nil), source_uid: "vol-#{date}-#{i}", day: zones.day_of(at) }
      end
      GlucoseReading.import(readings)
      Treatment.import(Array.new(per_day / 4) do |i|
        at = midnight + (i * 1100).seconds
        { occurred_at: at, day: zones.day_of(at), kind: %w[bolus smb temp_basal carbs][i % 4], insulin: (i % 4 < 2 ? 0.5 * i : nil),
          carbs: (i % 4 == 3 ? 12.0 : nil), rate: (i % 4 == 2 ? 0.85 : nil), duration_min: (i % 4 == 2 ? 30.0 : nil),
          automatic: i.odd?, label: "Vol #{i}", source_uid: "vol-t-#{date}-#{i}", raw: { "n" => i, "nested" => { "a" => [ 1, 2.5, nil ] } } }
      end)
      OnBoardSample.import(Array.new(per_day / 3) do |i|
        at = midnight + (i * 860).seconds
        { sampled_at: at, day: zones.day_of(at), iob: (i % 9) - 2.25, basal_iob: -0.1 * i, bolus_iob: 0.05 * i, cob: (i % 5) * 4.0,
          device: "Trio", source_uid: "vol-s-#{date}-#{i}" }
      end)
    end
  end

  # ---- the round trip ---------------------------------------------------

  test "a file taken into a new Diaberry makes the same file again" do
    build_a_small_diary
    add_volume
    before = export

    erase_everything
    a_new_account
    result = restore(before, batch: 200)

    assert_equal before, export, "line for line, the header's moment and all"
    assert_equal before.last["counts"].slice(*Berry::Restore::MACHINE.map(&:type)), result.inserted
    assert_equal 0, result.skipped.values.sum
  end

  test "the synthetic diary, every screen's worth of it, comes back the same" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable
    with_env("DAYS" => "8", "QUIET" => "1", "TZ" => nil) { Rake::Task["dev:seed_synthetic"].invoke }
    before = export

    erase_everything
    a_new_account
    restore(before, batch: 500)
    after = export

    assert_equal before.length, after.length
    before.zip(after).each { |was, now| assert_equal was, now, "#{was['t']} #{was['id'] || was['source_uid']}" }
    assert Zones::Verify.new(user: User.sole_user).run.clean?, "every row is filed under the day the timeline says"
  end

  test "the day totals come back with it, and every row is filed where the timeline says" do
    build_a_small_diary
    add_volume
    days = GlucoseReading.distinct.pluck(:day).sort
    days.each { DayStat.recompute(it, user: User.sole_user) }
    totals = DayStat.order(:day).pluck(:day, :readings_count, :avg_mgdl, :pct_target)
    before = export

    erase_everything
    a_new_account
    restore(before)

    assert_equal totals, DayStat.order(:day).pluck(:day, :readings_count, :avg_mgdl, :pct_target)
    assert Zones::Verify.new(user: User.sole_user).run.clean?
  end

  # ---- what is replaced, and what is not ---------------------------------

  test "what the person wrote is replaced, the account's own doors are not" do
    build_a_small_diary
    before = export
    erase_everything
    user = a_new_account
    passkey = user.passkeys.create!(external_id: "new-cred", public_key: "k", nickname: "New phone")
    credential, = UploadCredential.mint!(claimed: true)
    share, = Array(Share.mint!(name: "New follower", kind: "person"))
    webauthn_id = user.webauthn_id

    restore(before)
    user.reload

    assert_equal "Mia Molvik", user.name
    assert_equal "mmol", user.units
    assert_equal "24h", user.clock
    assert_equal Date.new(2001, 3, 14), user.date_of_birth
    assert_equal "Europe/Oslo", user.timezone
    assert_equal [ "Sick" ], Tag.pluck(:name), "the seeded tags are gone, the file's are here"
    assert_equal Time.utc(2026, 9, 2, 6, 0, 0, 500_000), user.patterns_seen_at

    assert_equal [ "loop", "default", webauthn_id, Time.utc(2026, 9, 30, 8) ],
                 [ user.aid_app, user.source_mode, user.webauthn_id, user.setup_finished_at ], "app, mode, account key, setup"
    assert Passkey.exists?(passkey.id)
    assert UploadCredential.exists?(credential.id)
    assert Share.exists?(share.id)
    assert_equal 1, Share.count, "no follower from the file, and the new one is still here"
  end

  test "the profile's zone is the home there is, and a file without zone periods gets a first home" do
    build_a_small_diary
    lines = export
    lines.reject! { it["t"] == "zone_period" }
    lines.last["counts"]["zone_period"] = 0
    erase_everything
    a_new_account

    restore(lines)

    assert_equal [ [ "home", "Europe/Oslo" ] ], ZonePeriod.pluck(:kind, :zone)
    assert_equal "Europe/Oslo", User.sole_user.timezone
  end

  test "the photo is replaced, and a file with none leaves none" do
    build_a_small_diary
    with_photo = export
    without = export.reject { it["t"] == "avatar" }.tap { it.last["counts"]["avatar"] = 0 }
    erase_everything
    user = a_new_account
    user.avatar.attach(io: StringIO.new("old"), filename: "old.png", content_type: "image/png")

    restore(with_photo)
    assert_equal "mia.png", user.reload.avatar.filename.to_s
    assert_equal [ 137, 80, 78, 71 ], user.avatar.download.bytes.first(4), "the file's bytes, not the old photo's"

    restore(without)
    assert_not user.reload.avatar.attached?
  end

  # ---- a reading is never deleted ----------------------------------------

  test "a reading that was there before is there after, older than the file, newer, and overlapping" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account
    zones = Zones::Timeline.for(user)
    at = ->(time) { { measured_at: time, value_mgdl: 111, day: zones.day_of(time) } }
    older = Time.utc(2026, 1, 1, 12)
    newer = Time.utc(2026, 10, 15, 12)
    overlap = Time.utc(2026, 9, 28, 22) # the file's first reading, sgv-1
    GlucoseReading.import([ at.(older).merge(source_uid: "sgv-#{older.to_i}"), at.(newer).merge(source_uid: "sgv-#{newer.to_i}"),
                            at.(overlap).merge(source_uid: "sgv-#{overlap.to_i}", value_mgdl: 222, trend: "Live") ])
    lines.find { it["source_uid"] == "sgv-1" }.merge!("source_uid" => "sgv-#{overlap.to_i}")

    result = restore(lines)

    assert_equal 4, GlucoseReading.count, "the file's two, less the one already there, plus the other two"
    assert_equal 111, GlucoseReading.find_by!(source_uid: "sgv-#{older.to_i}").value_mgdl
    assert_equal 111, GlucoseReading.find_by!(source_uid: "sgv-#{newer.to_i}").value_mgdl
    live = GlucoseReading.find_by!(source_uid: "sgv-#{overlap.to_i}")
    assert_equal [ 222, "Live" ], [ live.value_mgdl, live.trend ], "whatever arrived first stays"
    assert_equal({ "reading" => 1 }, result.inserted.select { |_, count| count.positive? }.slice("reading"))
    assert_equal 1, result.skipped["reading"]
  end

  test "taking the same file in twice adds nothing the second time" do
    build_a_small_diary
    add_volume
    lines = export
    erase_everything
    a_new_account

    restore(lines, batch: 150)
    counts = table_counts
    again = restore(lines, batch: 150)

    assert_equal counts.except("day_stats"), table_counts.except("day_stats")
    assert_equal 0, again.inserted.values.sum
    assert_equal export, lines
  end

  test "rows that were filed under another clock are filed again when the file brings a new one" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account(timezone: "UTC")
    late = Time.utc(2026, 9, 1, 20) # 22:00 in Oslo, 21:00 UTC: the 1st on a UTC clock, the 1st in Oslo too
    early = Time.utc(2026, 9, 1, 23) # the 2nd in Oslo
    GlucoseReading.import([ { measured_at: late, value_mgdl: 100, source_uid: "sgv-#{late.to_i}", day: late.to_date },
                            { measured_at: early, value_mgdl: 100, source_uid: "sgv-#{early.to_i}", day: early.to_date } ])
    DayStat.recompute(Date.new(2026, 9, 1), user: user)
    assert_equal Date.new(2026, 9, 1), GlucoseReading.find_by!(source_uid: "sgv-#{early.to_i}").day

    restore(lines)

    assert_equal Date.new(2026, 9, 2), GlucoseReading.find_by!(source_uid: "sgv-#{early.to_i}").day, "Oslo's clock is the file's"
    assert_equal Date.new(2026, 9, 1), GlucoseReading.find_by!(source_uid: "sgv-#{late.to_i}").day
    assert Zones::Verify.new(user: User.sole_user).run.clean?
  end

  test "rows already filed under the clock the file brings are left alone" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account(timezone: "Europe/Oslo")
    at = Time.utc(2026, 9, 1, 23)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 100, source_uid: "sgv-#{at.to_i}", day: Date.new(2026, 9, 2) } ])

    assert_no_difference -> { Zones::Refile.new(at, at, user: user).run.size } do
      restore(lines)
    end
    assert_equal Date.new(2026, 9, 2), GlucoseReading.find_by!(source_uid: "sgv-#{at.to_i}").day
  end

  test "the day totals follow a new target range, for days the file did not touch" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account
    at = Time.utc(2026, 5, 1, 12)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 170, source_uid: "sgv-#{at.to_i}", day: Zones::Timeline.for(user).day_of(at) } ])
    DayStat.recompute(Date.new(2026, 5, 1), user: user)
    assert_equal 160.0, DayStat.find_by!(day: Date.new(2026, 5, 1)).range_high_mgdl

    restore(lines)

    assert_equal User.sole_user.high_mgdl, DayStat.find_by!(day: Date.new(2026, 5, 1)).range_high_mgdl
  end

  # ---- ids, callbacks, and what is sealed ---------------------------------

  test "a tag, a question or a Therapy change made after a restore gets an id above every restored one" do
    build_a_small_diary
    Tag.create!(id: 4000, name: "High id", position: 9)
    Therapy::Change.create!(id: 7000, sheet: Therapy::Sheet.first, kind: "change", changed_on: Date.new(2026, 8, 25),
                            setting_key: "algo/dia", setting_name: "DIA", old_value: "7", new_value: "8")
    lines = export
    erase_everything
    a_new_account

    restore(lines)

    restored_question = Question.maximum(:id)
    assert_operator Tag.create!(name: "After").id, :>, 4000
    assert_operator Question.create!(text: "After").id, :>, restored_question
    assert_operator Therapy::Change.create!(sheet: Therapy::Sheet.first, kind: "change", changed_on: Date.new(2026, 9, 1),
                                            setting_key: "algo/dia", setting_name: "DIA", old_value: "8", new_value: "9").id, :>, 7000
  end

  test "restored rows keep the positions the file gives them, and no experiment is decided again" do
    build_a_small_diary
    Experiment.create!(id: 2, text: "An old run", window: "all", days: 7, started_on: Date.new(2026, 8, 1), source: "manual",
                       state: "running")
    lines = export
    erase_everything
    a_new_account

    clear_enqueued_jobs
    assert_no_enqueued_jobs(only: ExperimentVerdictJob) { restore(lines) }

    assert_equal [ 1, 2 ], Experiment.order(:id).pluck(:id)
    assert_equal 1, Tag.find_by!(name: "Sick").position
    assert_equal 1, Question.first.position
  end

  test "the user is touched and the timeline that was remembered is not the one left" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account
    stale = Current.zones = Zones::Timeline.single("UTC")
    stamp = user.reload.updated_at

    travel_to 1.hour.from_now do
      restore(lines)
    end

    assert_operator user.reload.updated_at, :>, stamp
    assert_not stale.equal?(Current.zones), "the memoised timeline was from before the file's zones"
    assert_equal "Europe/Oslo", Current.zones.zone_at(Time.utc(2026, 9, 1)).name
  end

  # T5: the plaintext goes in, the attribute type seals it, and nothing is sealed twice.
  test "every sealed column is sealed on disk after a restore, and reads back as it was" do
    build_a_small_diary
    lines = export
    erase_everything
    a_new_account

    restore(lines)

    sealed = Berry::RECORDS.select(&:model).flat_map { |record| (record.model.encrypted_attributes || []).map { [ record, it.to_s ] } }
    assert_operator sealed.length, :>=, 12, "the list of sealed columns is not empty by accident"
    connection = ActiveRecord::Base.connection
    sealed.each do |record, column|
      raw = connection.select_values("SELECT #{connection.quote_column_name(column)} FROM #{record.table} WHERE #{connection.quote_column_name(column)} IS NOT NULL")
      assert_predicate raw, :any?, "#{record.table}.#{column} has a value to look at"
      raw.each { assert it.start_with?('{"p":"'), "#{record.table}.#{column} is not sealed" }
    end
    assert_equal "Mia Molvik", User.sole_user.name
    assert_equal export, lines, "sealed once, and only once: reading it back gives what was written"
  end

  # ---- progress, failure, and starting again ------------------------------

  test "the progress says where it is, in order, and ends done" do
    build_a_small_diary
    add_volume(days: 2, per_day: 120)
    lines = export
    erase_everything
    a_new_account
    seen = []

    restore(lines, batch: 100, observer: ->(progress) { seen << progress.slice(:state, :phase, :done, :total) })

    phases = seen.map { it[:phase] }.compact.chunk_while { |a, b| a == b }.map(&:first)
    assert_equal %w[ checking writing filing refiling totals finishing ], phases
    filing = seen.select { it[:phase] == "filing" }
    assert_equal filing.map { it[:done] }.sort, filing.map { it[:done] }, "never backwards"
    assert_equal filing.last[:total], filing.last[:done]
    assert_equal({ state: "done", phase: nil, done: filing.last[:total], total: filing.last[:total] }, seen.last)
    assert_equal "done", Berry::Restore.progress[:state]
    assert_not Berry::Restore.running?
  end

  test "it is running while it runs, and a restore that has gone quiet is not" do
    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "running", phase: "filing", done: 1, total: 9, at: Time.current.to_f })
    assert Berry::Restore.running?

    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "running", phase: "filing", done: 1, total: 9, at: 11.minutes.ago.to_f })
    assert_not Berry::Restore.running?, "a bar with nothing moving is worse than none"

    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "failed", at: Time.current.to_f })
    assert_not Berry::Restore.running?
  end

  test "a file that is refused says why in the progress and writes nothing" do
    build_a_small_diary
    lines = export
    lines.find { it["t"] == "treatment" }["kind"] = "teleport"
    erase_everything
    a_new_account
    before = table_counts

    error = assert_raises(Berry::Refused) { restore(lines) }

    assert_equal before, table_counts
    assert_equal "failed", Berry::Restore.progress[:state]
    assert_equal error.message, Berry::Restore.progress[:message]
  end

  # T15: a restore that stopped half way is finished by running it again.
  test "a restore that stops after some chunks is finished by running it again" do
    build_a_small_diary
    add_volume
    lines = export
    erase_everything
    a_new_account

    restore = Berry::Restore.new(berry_source(lines), batch: 120)
    flushes = 0
    restore.define_singleton_method(:flush) do |*args|
      raise ActiveRecord::StatementInvalid, "INSERT ... VALUES ('SECRET-VALUE-OF-THE-DIARY')" if (flushes += 1) > 12
      super(*args)
    end
    logged = StringIO.new
    was = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(logged)
    error = assert_raises(Berry::Restore::Failed) { restore.run }
    Rails.logger = was

    [ error.message, error.cause.to_s, logged.string, Berry::Restore.progress.to_s ].each do |text|
      assert_no_match(/SECRET-VALUE/, text, "a failed insert is its rows; none of it is said")
    end
    assert_equal "failed", Berry::Restore.progress[:state]
    assert_equal I18n.t("berry.restore.failed"), Berry::Restore.progress[:message]
    assert_operator GlucoseReading.count, :>, 0
    assert_operator GlucoseReading.count, :<, lines.last["counts"]["reading"], "it did stop part of the way"

    Berry::Restore.new(berry_source(lines), batch: 120).run

    assert_equal lines, export
    assert_equal lines.last["counts"]["reading"], GlucoseReading.count, "none twice"
  end

  test "a busy database is waited for, not failed on" do
    build_a_small_diary
    lines = export
    erase_everything
    a_new_account

    restore = Berry::Restore.new(berry_source(lines))
    tried = 0
    restore.define_singleton_method(:sleep) { |_| nil }
    GlucoseReading.singleton_class.prepend(Module.new do
      define_method(:insert_all) do |*args, **kwargs|
        raise ActiveRecord::StatementTimeout, "busy" if (tried += 1) < 3
        super(*args, **kwargs)
      end
    end)
    restore.run

    assert_operator tried, :>=, 3
    assert_equal 2, GlucoseReading.count
  end

  test "an account erased under a restore ends it quietly, with nothing more written" do
    build_a_small_diary
    add_volume
    lines = export
    erase_everything
    user = a_new_account
    erased = false

    result = Berry::Restore.new(berry_source(lines), batch: 100, observer: lambda { |progress|
      next if erased || progress[:phase] != "filing" || progress[:done].zero?

      erased = true
      User.where(id: user.id).delete_all
    }).run

    assert_nil result
    assert_operator GlucoseReading.count, :<, lines.last["counts"]["reading"]
    assert_nil Berry::Restore.progress, "an account that is gone has no progress to show"
  end

  # ---- the Sidecar catch-up ----------------------------------------------

  test "a Sidecar account asks its Nightscout for everything after the file's last reading" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account(source_mode: "sidecar")
    user.create_nightscout_connection!(url: "https://ns.example.com", api_secret: "x", status: "ok")

    travel_to Time.utc(2026, 10, 10, 12) do
      assert_enqueued_with(job: BackfillJob, args: [ { target_days: 14 } ]) { restore(lines) } # 9.2 days, 10 whole, and two
    end
  end

  test "however long ago the file was made, the walk is bounded" do
    build_a_small_diary
    lines = export
    erase_everything
    user = a_new_account(source_mode: "sidecar")
    user.create_nightscout_connection!(url: "https://ns.example.com", api_secret: "x", status: "ok")

    travel_to Time.utc(2046, 10, 10) do
      assert_enqueued_with(job: BackfillJob, args: [ { target_days: Nightscout::Backfill::EVERYTHING } ]) { restore(lines) }
    end
  end

  test "a Default mode account has no Nightscout to ask" do
    build_a_small_diary
    lines = export
    erase_everything
    a_new_account(source_mode: "default")

    assert_no_enqueued_jobs(only: BackfillJob) { restore(lines) }
  end

  # ---- the job ----------------------------------------------------------

  def staged(lines)
    ActiveStorage::Blob.create_and_upload!(io: berry_source(lines), filename: "diaberry.berry", content_type: "application/octet-stream")
  end

  test "the job takes the staged file in and then lets it go" do
    build_a_small_diary
    lines = export
    erase_everything
    a_new_account
    blob = staged(lines)

    BerryRestoreJob.perform_now(blob)

    assert_equal lines, export
    assert_not ActiveStorage::Blob.exists?(blob.id), "the staged file is purged once it is in"
  end

  test "the job keeps the staged file when it could not, so it can be run again" do
    build_a_small_diary
    lines = export
    lines.find { it["t"] == "treatment" }["kind"] = "teleport"
    erase_everything
    a_new_account
    blob = staged(lines)

    assert_nothing_raised { BerryRestoreJob.perform_now(blob) }

    assert ActiveStorage::Blob.exists?(blob.id)
    assert_equal "failed", Berry::Restore.progress[:state]
  end

  test "the job has nothing to do in a Diaberry that has no account" do
    build_a_small_diary
    blob = staged(export)
    erase_everything

    assert_nothing_raised { BerryRestoreJob.perform_now(blob) }
    assert_equal 0, User.count
  end

  test "one restore at a time, in the backfill queue" do
    assert_equal "backfill", BerryRestoreJob.new.queue_name
    assert_equal 1, BerryRestoreJob.concurrency_limit
    assert_equal 2.hours, BerryRestoreJob.concurrency_duration
  end

  # ---- rake -------------------------------------------------------------

  test "berry:restore takes a file into the account there is" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("berry:restore")
    build_a_small_diary
    lines = export
    erase_everything
    a_new_account

    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      file.write(berry_source(lines).string)
      file.flush

      out, = capture_io do
        with_env("FILE" => file.path) do
          Rake::Task["berry:restore"].reenable
          Rake::Task["berry:restore"].invoke
        end
      end
      assert_match(/Done\./, out)
      assert_match(/reading\s+2 added, 0 already there/, out)
    end
    assert_equal lines, export
  end

  # A locked backup (SPEC §8.12.7) over SSH: the password is typed at the terminal
  # and is never an argument or a variable.
  test "berry:restore opens a locked backup with a password typed at the terminal" do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("berry:restore")
    build_a_small_diary
    lines = export
    erase_everything
    a_new_account

    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      File.open(file.path, "wb") { |out| Berry::Lock.seal("typed at a terminal", to: out) { it.write(berry_source(lines).string) } }
      keyboard = Class.new do
        def tty? = true
        def noecho = yield(StringIO.new("typed at a terminal\n"))
      end.new
      was = $stdin
      begin
        $stdin = keyboard
        out, err = capture_io do
          with_env("FILE" => file.path) do
            Rake::Task["berry:restore"].reenable
            Rake::Task["berry:restore"].invoke
          end
        end
      ensure
        $stdin = was
      end
      assert_match(/Done\./, out)
      assert_match(/Password: /, err)
      assert_no_match(/typed at a terminal/, out + err)
    end
    assert_equal lines, export
  end

  test "berry:check says what a wrong password was, and berry:restore with no terminal says how to open it first" do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("berry:check")
    build_a_small_diary
    lines = export

    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      File.open(file.path, "wb") { |out| Berry::Lock.seal("typed at a terminal", to: out) { it.write(berry_source(lines).string) } }
      with_env("FILE" => file.path) do
        Rake::Task["berry:check"].reenable
        error = assert_raises(SystemExit) { capture_io { Rake::Task["berry:check"].invoke } }
        assert_not error.success?
        out, err = capture_io do
          assert_raises(SystemExit) { Rake::Task["berry:check"].tap(&:reenable).invoke }
        end
        assert_match(/age -d #{Regexp.escape(file.path)}/, err + out)
      end
    end
  end

  test "berry:restore will not replace a production account's writing without being told to" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("berry:restore")
    build_a_small_diary

    was = Rails.env
    begin
      Rails.env = "production"
      with_env("FILE" => __FILE__, "CONFIRM" => nil) do
        Rake::Task["berry:restore"].reenable
        error = assert_raises(SystemExit) { capture_io { Rake::Task["berry:restore"].invoke } }
        assert_not error.success?
      end
    ensure
      Rails.env = was
    end
    assert_equal "Mia Molvik", User.sole_user.name
  end

  test "berry:restore needs an account to restore into" do
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("berry:restore")
    build_a_small_diary
    lines = export
    erase_everything

    Tempfile.create([ "diaberry", ".berry" ], binmode: true) do |file|
      file.write(berry_source(lines).string)
      file.flush
      with_env("FILE" => file.path) do
        Rake::Task["berry:restore"].reenable
        assert_raises(SystemExit) { capture_io { Rake::Task["berry:restore"].invoke } }
      end
    end
    assert_equal 0, User.count
  end
end
