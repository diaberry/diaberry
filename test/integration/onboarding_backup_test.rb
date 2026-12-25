require "test_helper"

# Moving house through the front door (SPEC §8.1, §8.12.5): the welcome screen's
# link, a file chosen and read before it is kept, the questions it answers left
# out, the two it never answers asked as always, and the setup screen that
# reports the history coming across. The wizard without a file is
# `onboarding_test.rb`'s, and is untouched.
class OnboardingBackupTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  MADE = Time.utc(2026, 9, 30, 12)

  setup do
    build_a_small_diary
    add_some_readings
    @lines = written_berry_lines(now: MADE)
    erase_everything
    Rails.cache.clear
  end

  teardown { FileUtils.rm_f(@uploads.to_a) }

  def add_some_readings
    zones = Zones::Timeline.for(User.sole_user)
    GlucoseReading.import(Array.new(40) do |i|
      at = Time.utc(2026, 9, 25) + (i * 5).minutes
      { measured_at: at, value_mgdl: 100 + i, source_uid: "more-#{i}", day: zones.day_of(at) }
    end)
  end

  # A file on disk to choose, as a browser would send it.
  def backup(lines = @lines)
    @uploads ||= []
    path = Rails.root.join("tmp", "backup-#{SecureRandom.hex(4)}.berry").to_s
    File.binwrite(path, berry_source(lines).string)
    @uploads << path
    Rack::Test::UploadedFile.new(path, "application/octet-stream")
  end

  def choose(file = backup)
    patch onboarding_path(step: "berry"), params: { action_name: "stay", onboarding: { berry: file } }
  end

  def table_counts
    connection = ActiveRecord::Base.connection
    connection.tables.to_h { [ it, connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(it)}") ] }
  end

  def wizard = Onboarding::State.load(session)

  # Through the two questions that are always asked, then the passkey.
  def walk_to_the_account(app: "loop")
    patch onboarding_path(step: "berry")
    assert_redirected_to onboarding_path(step: "treatment")
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { aid_app: app } }
    patch onboarding_path(step: "connect")
    assert_redirected_to onboarding_path(step: "account")
  end

  # To the address the real button posts to, which is not a step at all.
  def create_the_account
    patch onboarding_path(step: "done"),
          params: { action_name: "create", credential: created_credential.to_json,
                    onboarding: { timezone: "America/New_York" } }
  end

  # ---- the door -------------------------------------------------------------

  test "the welcome screen has the big button, and a quiet way in for a backup file" do
    get onboarding_path

    assert_select "form.button_to button", text: "Set up Diaberry"
    assert_select "a.link-button[href=?]", onboarding_path(step: "berry"), text: "Import from backup"
    assert_select "a[href=?]", new_session_path, 0
  end

  test "the step asks for a file, with nothing to continue with until there is one" do
    get onboarding_path(step: "berry")

    assert_response :success
    assert_select "h1", text: "Choose your backup file."
    assert_select "input[type=file][name=?]", "onboarding[berry]"
    assert_select "input[type=file][accept]", 0, "an extension with no registered type can grey the file out on an iPhone"
    assert_select "input[type=submit][value=?]", "Use this file", 0
    assert_select "form.button_to button", text: "Back", count: 1
  end

  # ---- choosing a file ---------------------------------------------------------

  test "a file is read before it is kept, and what it says becomes the wizard's answers" do
    assert_difference -> { ActiveStorage::Blob.count }, 1 do
      choose
    end

    assert_redirected_to onboarding_path(step: "berry")
    assert wizard.berry_staged?
    assert_equal "Mia Molvik", wizard.name
    assert_equal Date.new(2001, 3, 14), wizard.date_of_birth
    assert_equal "mmol", wizard.units
    assert_equal "Europe/Oslo", wizard.home_zone
    assert_nil wizard.aid_app
    assert_nil wizard.source_mode
    assert_equal wizard.berry_blob.download, File.binread(@uploads.last), "what is kept is the file, byte for byte"
  end

  test "what it found is said back, so the wrong file is seen before it is used" do
    choose
    follow_redirect!

    assert_select "h1", text: "Your backup is ready."
    assert_select ".onboard__backup-who", text: "Mia Molvik"
    assert_select ".onboard__photo-note", text: /Readings from 25 Sep 2026 to 29 Sep 2026\./
    assert_select ".onboard__photo-note", text: "42 readings, 1 treatment, 1 visit, 1 report, 1 experiment and 2 Therapy changes."
    assert_select "label.pill", text: /Choose another/
    assert_select "input[type=submit][value=?]", "Use this file"
    assert_no_match(/\.berry|berry file/i, css_select(".onboard__step").text, "nobody knows what that is")
  end

  test "choosing another replaces the first and lets the old file go" do
    choose
    first = wizard.berry_signed_id

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { choose }

    assert_not_equal first, wizard.berry_signed_id
    assert wizard.berry_staged?
  end

  # ---- a file that cannot be used ---------------------------------------------

  test "a file the database would turn away is refused in the wizard's own words, and kept nowhere" do
    @lines.find { it["t"] == "treatment" }["kind"] = "teleport"
    number = @lines.index { it["t"] == "treatment" } + 1
    before = table_counts

    choose

    assert_response :unprocessable_entity
    assert_select ".notice--alert, .flash", text: "This backup has something Diaberry cannot use in it (treatment, line #{number})."
    assert_not wizard.berry_staged?
    assert_equal 0, ActiveStorage::Blob.count, "a refused file never lands on the disk"
    assert_equal before, table_counts
  end

  test "something that is not a backup says so" do
    Tempfile.create([ "notes", ".txt" ]) do |notes|
      notes.write("date,time,glucose\n2026-09-01,07:30,6.7\n")
      notes.flush

      choose(Rack::Test::UploadedFile.new(notes.path, "text/plain"))
    end

    assert_response :unprocessable_entity
    assert_match "That is not a Diaberry backup file.", response.body
  end

  test "a backup from a newer Diaberry says to update, not that it is wrong" do
    @lines.first["format"] = 2

    choose

    assert_response :unprocessable_entity
    assert_match "made by a newer Diaberry", response.body
  end

  test "a refused file leaves an earlier choice where it was" do
    choose
    staged = wizard.berry_signed_id
    @lines.find { it["t"] == "reading" }["value_mgdl"] = 6.7

    choose

    assert_response :unprocessable_entity
    assert_equal staged, wizard.berry_signed_id
    assert_equal "Mia Molvik", wizard.name
  end

  test "a file can be chosen a few times a minute and then not" do
    6.times { choose(backup([ @lines.first ])) }
    assert_not_equal 429, response.status

    choose(backup([ @lines.first ]))

    assert_response :too_many_requests
  end

  test "choosing a photo does not use up the backup's tries" do
    10.times { patch onboarding_path(step: "photo"), params: { action_name: "stay" } }

    choose

    assert_redirected_to onboarding_path(step: "berry")
  end

  # ---- the path -----------------------------------------------------------------

  test "with a file the wizard goes from the receipt to the two questions about this server's doors" do
    choose
    path = wizard.visible_steps

    assert_equal %w[welcome berry treatment aid connect account setup], path
    get onboarding_path(step: "berry")
    get onboarding_path(step: "treatment")
    assert_select "h1", text: "How do you take your insulin?"
    get onboarding_path(step: "aid")
    assert_select ".berry-ring circle[data-controller]", true, "the ring still travels when the step does"
  end

  test "Back from the receipt is the welcome screen, and the big button starts without the file" do
    choose
    patch onboarding_path(step: "berry"), params: { action_name: "back" }
    assert_redirected_to onboarding_path(step: "welcome")
    assert wizard.berry_staged?, "going back is not starting over"

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { patch onboarding_path(step: "welcome") }

    assert_redirected_to onboarding_path(step: "intro")
    assert_not wizard.berry_staged?
    assert_nil wizard.name
    assert_includes wizard.visible_steps, "intro"
  end

  test "pressing the big button with no file, having walked a little, forgets nothing" do
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Someone" } }
    patch onboarding_path(step: "units"), params: { onboarding: { units: "mgdl" } }

    patch onboarding_path(step: "welcome")

    assert_equal [ "aid", "Someone", "mgdl" ], [ wizard.treatment, wizard.name, wizard.units ]
  end

  test "a file the sweep has taken is forgotten, and the wizard is as if none had been chosen" do
    choose
    ActiveStorage::Blob.find_signed(wizard.berry_signed_id).delete
    ActiveStorage::Blob.where(id: ActiveStorage::Blob.find_signed(wizard.berry_signed_id).id).delete_all

    get onboarding_path(step: "treatment")

    assert_not wizard.berry_staged?
    assert_nil wizard.name
  end

  test "Continue without choosing anything is refused" do
    patch onboarding_path(step: "berry")

    assert_response :unprocessable_entity
    assert_match "Choose your backup file first.", response.body
  end

  test "the history chips are not asked for on the Nightscout step: the file is the history" do
    choose
    patch onboarding_path(step: "berry")
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }

    get onboarding_path(step: "connect")

    assert_select "input[name=?]", "onboarding[nightscout_url]"
    assert_select "input[name=?]", "onboarding[import_range]", 0
  end

  # ---- the account and the setup screen ---------------------------------------------

  test "the account is made from the file's answers and this server's own choices" do
    choose
    walk_to_the_account(app: "loop")
    assert_enqueued_with(job: BerryRestoreJob) { create_the_account }

    user = User.sole_user
    assert_redirected_to onboarding_path(step: "setup")
    assert_equal "Mia Molvik", user.name
    assert_equal "Europe/Oslo", user.timezone, "the file's home, not the phone's"
    assert_equal "loop", user.aid_app, "the app was chosen here, never taken from the file"
    assert_equal "default", user.source_mode
    assert_equal 0, Share.count
    assert_equal 1, UploadCredential.count
    assert_not_nil Passkey.find_by(user: user)
  end

  # T12: two walks would race, and the wizard's depth is a guess the file knows
  # better. The restore asks for the walk itself, reaching to the file's last reading.
  test "a Nightscout account does not start the wizard's own history walk: the restore asks for one" do
    stub_nightscout
    choose
    patch onboarding_path(step: "berry")
    patch onboarding_path(step: "treatment"), params: { onboarding: { treatment: "aid" } }
    patch onboarding_path(step: "aid"), params: { onboarding: { source_mode: "sidecar" } }
    patch onboarding_path(step: "connect"),
          params: { onboarding: { nightscout_url: "https://mia-cgm.example.com", nightscout_secret: "secret" } }
    assert_redirected_to onboarding_path(step: "account")

    assert_no_enqueued_jobs(only: BackfillJob) { create_the_account }
    assert_not_nil User.sole_user.nightscout_connection

    travel_to Time.utc(2026, 10, 10, 12) do
      assert_enqueued_with(job: BackfillJob, args: [ { target_days: 14 } ]) do
        perform_enqueued_jobs(only: BerryRestoreJob)
      end
    end
  end

  test "the setup screen reports the history coming across, and then the restored diary is there" do
    choose
    walk_to_the_account
    create_the_account

    get onboarding_path(step: "setup")
    assert_select ".setup__title", text: "Setting up your Diaberry"
    assert_select ".setup__sub", text: "Reading your backup."
    assert_select ".setup-tile[data-state=waiting]", 14, "the days are empty until they are added up"
    assert_select "[class*=bar], progress, [role=progressbar]", count: 0, message: "no bar anywhere"

    perform_enqueued_jobs

    user = User.sole_user
    assert_equal "done", Berry::Restore.progress[:state]
    assert_equal 42, GlucoseReading.count
    assert_equal [ "Sick" ], Tag.pluck(:name), "the file's tags, not the wizard's library"
    assert_equal "loop", user.aid_app
    assert_equal "trio", Therapy::Sheet.sole.aid_app, "the sheet is the file's; the account's app is this wizard's"
    assert_equal 0, ActiveStorage::Blob.where(filename: "diaberry.berry").count, "the staged file goes once it is in"

    get setup_progress_onboarding_path
    assert_select ".setup__title", text: "Still waiting on Loop."
  end

  test "a restore that failed offers to try again, and trying again queues it once more" do
    choose
    walk_to_the_account
    create_the_account
    Berry::Restore.fail!

    get setup_progress_onboarding_path
    assert_select ".setup__title", text: "Your history did not come across."
    assert_select ".setup__foot button", text: "Try again"
    assert_select ".setup__foot button", text: "Go in without history"

    assert_enqueued_with(job: BerryRestoreJob) { post restore_again_onboarding_path }

    assert_redirected_to onboarding_path(step: "setup")
    assert Berry::Restore.running?, "running at once, not after a worker gets to it"
  end

  test "with the file gone, only the way in is offered" do
    choose
    walk_to_the_account
    create_the_account
    Berry::Restore.fail!
    ActiveStorage::Blob.where(filename: "diaberry.berry").delete_all

    get setup_progress_onboarding_path

    assert_select ".setup__foot button", text: "Try again", count: 0
    assert_select ".setup__foot button", text: "Go in without history"
  end

  # Someone arriving with a backup has used Diaberry before. The tour is for the
  # first diary, so it is already over for them (SPEC §8.13).
  test "an account made from a backup is not offered the tour" do
    choose
    walk_to_the_account
    create_the_account
    post enter_onboarding_path

    assert_not_nil User.sole_user.tour_finished_at
    get diary_path
    assert_select "#tour", count: 0
  end

  test "going in without history keeps the account as it is" do
    choose
    walk_to_the_account
    create_the_account
    Berry::Restore.fail!

    post enter_onboarding_path

    assert_redirected_to root_path
    assert_not_nil User.sole_user.setup_finished_at
  end

  test "a stranger cannot ask for a restore again" do
    choose
    walk_to_the_account
    create_the_account
    delete session_path

    assert_no_enqueued_jobs { post restore_again_onboarding_path }
    assert_response :not_found
  end

  # ---- a locked backup (SPEC §8.12.7) ----------------------------------------------
  #
  # Locked by the real age, the way the download locks it, so these skip where
  # there is none. After the password it is the receipt and the path any backup
  # has, and the account's restore opens the plain copy: the password is spent
  # on opening and nothing keeps it.

  LOCK = "the password it was locked with".freeze

  def need_age!
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
  end

  def locked_backup(lines = @lines, password: LOCK)
    @uploads ||= []
    path = Rails.root.join("tmp", "backup-#{SecureRandom.hex(4)}.berry").to_s
    File.open(path, "wb") { |file| Berry::Lock.seal(password, to: file) { it.write(berry_source(lines).string) } }
    @uploads << path
    Rack::Test::UploadedFile.new(path, "application/octet-stream")
  end

  def unlock(password = LOCK)
    patch onboarding_path(step: "berry"), params: { action_name: "stay", onboarding: { berry_password: password } }
  end

  test "a backup that was never locked is taken as it always was" do
    choose

    assert wizard.berry_staged?
    assert_not wizard.berry_locked?
    follow_redirect!
    assert_select "input[name=?]", "onboarding[berry_password]", 0
  end

  test "a locked backup asks for its password on the step, and says nothing of what is in it" do
    need_age!
    assert_difference -> { ActiveStorage::Blob.count }, 1 do
      choose(locked_backup)
    end

    assert_redirected_to onboarding_path(step: "berry")
    assert wizard.berry_locked?
    assert_not wizard.berry_staged?
    assert_nil wizard.name, "none of the wizard's answers are filled in from a file nobody has opened"
    follow_redirect!
    assert_select "h1", text: "This backup is locked."
    assert_select ".onboard__blurb, p", text: "Type the password you chose when you downloaded it."
    assert_select "input[type=password][name=?]", "onboarding[berry_password]"
    assert_select "input[type=submit][value=Unlock]"
    assert_select "input[type=submit][value=?]", "Use this file", 0, "nothing to use until it is opened"
    assert_select "label.pill", text: /Choose another/
    # Unlock is the footer's primary, where Use this file goes once it is open,
    # and rides on the password's own form.
    assert_select ".onboard__foot input.pill--primary[type=submit][value=Unlock][form=berry-unlock]"
    assert_select "form#berry-unlock input[type=password][name=?]", "onboarding[berry_password]"
    assert_no_match(/Mia Molvik/, response.body)
  end

  test "the right password opens it, and the step is the receipt any backup has" do
    need_age!
    choose(locked_backup)
    locked = wizard.berry_locked_id

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { unlock }

    assert_redirected_to onboarding_path(step: "berry")
    assert wizard.berry_staged?
    assert_not wizard.berry_locked?
    assert_not_equal locked, wizard.berry_signed_id
    assert_equal "Mia Molvik", wizard.name
    follow_redirect!
    assert_select "h1", text: "Your backup is ready."
    assert_select ".onboard__backup-who", text: "Mia Molvik"
    assert_select "input[type=submit][value=?]", "Use this file"
    assert_equal Zlib.gzip("").byteslice(0, 2), wizard.berry_blob.download.byteslice(0, 2), "the plain copy is what is kept"
  end

  test "a wrong password is said on the step and changes nothing" do
    need_age!
    choose(locked_backup)
    locked = wizard.berry_locked_id

    unlock("not the password it was locked with")

    assert_response :unprocessable_entity
    assert_select ".notice--alert, .flash", text: "That is not the password for this backup. Nothing was changed."
    assert wizard.berry_locked?
    assert_equal locked, wizard.berry_locked_id
    assert_not wizard.berry_staged?
    assert_select "input[name=?]", "onboarding[berry_password]"

    unlock
    assert wizard.berry_staged?, "and the right one still opens it"
  end

  test "Continue cannot get past a locked backup" do
    need_age!
    choose(locked_backup)

    patch onboarding_path(step: "berry")

    assert_response :unprocessable_entity
    assert_match "Choose your backup file first.", response.body
  end

  test "a locked backup that opens into something that is not one is refused and let go" do
    need_age!
    choose(locked_backup([ { "t" => "something else" } ]))

    unlock

    assert_response :unprocessable_entity
    assert_match "That is not a Diaberry backup file.", response.body
    assert_not wizard.berry_locked?
    assert_not wizard.berry_staged?
  end

  test "choosing another file replaces a locked one and lets it go" do
    need_age!
    choose(locked_backup)

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { choose }

    assert_not wizard.berry_locked?
    assert wizard.berry_staged?
    assert_equal "Mia Molvik", wizard.name
  end

  test "choosing a locked file after an open one lets the open one go, answers and all" do
    need_age!
    choose
    assert_equal "Mia Molvik", wizard.name

    choose(locked_backup)

    assert wizard.berry_locked?
    assert_not wizard.berry_staged?
    assert_nil wizard.name
  end

  test "the big button forgets a locked file too" do
    need_age!
    choose(locked_backup)

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { patch onboarding_path(step: "welcome") }

    assert_not wizard.berry_locked?
  end

  test "a locked file the sweep has taken is forgotten" do
    need_age!
    choose(locked_backup)
    ActiveStorage::Blob.where(id: wizard.berry_locked_blob.id).delete_all

    get onboarding_path(step: "berry")

    assert_not wizard.berry_locked?
    assert_select "input[type=file]"
  end

  test "an age that is not there is said when the file is chosen" do
    old = ENV["PATH"]
    need_age!
    file = locked_backup
    ENV["PATH"] = Dir.tmpdir
    Berry::Lock.instance_variable_set(:@available, nil)

    choose(file)

    assert_response :unprocessable_entity
    assert_match "This server cannot open locked backups because age is missing from it.", response.body
    assert_not wizard.berry_locked?
  ensure
    ENV["PATH"] = old
    Berry::Lock.instance_variable_set(:@available, nil)
  end

  test "passwords can be tried a few times a minute and then not" do
    need_age!
    choose(locked_backup)
    5.times { unlock("not the password it was locked with") }

    unlock

    assert_response :too_many_requests
  end

  test "the account is made from a locked backup once it is open, and its restore never needs the password" do
    need_age!
    choose(locked_backup)
    unlock
    walk_to_the_account
    assert_enqueued_with(job: BerryRestoreJob) { create_the_account }

    perform_enqueued_jobs

    assert_equal "done", Berry::Restore.progress[:state]
    assert_equal "Mia Molvik", User.sole_user.name
    assert_equal 42, GlucoseReading.count
  end

  test "the password is in no log and in no session" do
    need_age!
    choose(locked_backup)
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)
    secret = "a-password-nobody-may-read-in-a-log"

    unlock(secret)
    unlock

    assert_no_match(/#{Regexp.escape(secret)}|#{Regexp.escape(LOCK)}/, captured.string)
    assert_not_includes session.to_h.to_s, LOCK
    assert_not_includes session.to_h.to_s, secret
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  private

  def stub_nightscout
    json = { "Content-Type" => "application/json" }
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/status.json}).to_return(body: '{"status":"ok"}', headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/profile.json})
      .to_return(body: [ { "store" => { "D" => { "timezone" => "Europe/Oslo" } } } ].to_json, headers: json)
    stub_request(:get, %r{https://mia-cgm.example.com/api/v1/entries})
      .to_return(body: [ { "_id" => "a", "date" => 1_755_000_000_000, "sgv" => 120 } ].to_json, headers: json)
  end
end
