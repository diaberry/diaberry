require "test_helper"

# Importing from a backup, from the profile (SPEC §8.8 item 6b). It replaces what
# the person wrote, so it has Delete's gravity: a word and a passkey, asked for
# only after the file has been read and found whole.
class BerryImportTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  MADE = Time.utc(2026, 9, 30, 12)

  setup do
    build_a_small_diary
    @lines = written_berry_lines(now: MADE)
    erase_everything
    Rails.cache.clear

    @user = create_user_with_passkey(name: "Newcomer Nilsen", units: "mgdl", clock: "12h", low_mgdl: 80.0, high_mgdl: 160.0,
                                     timezone: "America/New_York", aid_app: "loop", source_mode: "default")
    Current.user = @user
    Tag.seed_library!
    @credential, = UploadCredential.mint!(claimed: true)
    @share, = Array(Share.mint!(name: "Mum", kind: "person"))
    @own = GlucoseReading.import([ { measured_at: Time.utc(2026, 9, 29, 6), value_mgdl: 99, source_uid: "sgv-own",
                                     day: Date.new(2026, 9, 29) } ])
    sign_in_with_passkey
  end

  teardown { FileUtils.rm_f(@uploads.to_a) }

  def backup(lines = @lines)
    @uploads ||= []
    path = Rails.root.join("tmp", "import-#{SecureRandom.hex(4)}.berry").to_s
    File.binwrite(path, berry_source(lines).string)
    @uploads << path
    Rack::Test::UploadedFile.new(path, "application/octet-stream")
  end

  def choose(file = backup) = post(berry_import_path, params: { berry_import: { file: file } })

  def agree(word: "REPLACE", credential: passkey_proof)
    patch berry_import_path, params: { confirm: word, credential: credential }
  end

  def stranger_assertion
    stranger = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    post options_session_path
    challenge = response.parsed_body["challenge"]
    stranger.create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    stranger.get(challenge: challenge).to_json
  end

  def table_counts
    connection = ActiveRecord::Base.connection
    connection.tables.to_h { [ it, connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(it)}") ] }
  end

  # ---- the door ---------------------------------------------------------

  test "nothing here is reachable without a session" do
    delete session_path

    [ [ :get, berry_import_path ], [ :post, berry_import_path ], [ :patch, berry_import_path ],
      [ :delete, berry_import_path ], [ :get, progress_berry_import_path ], [ :post, retry_berry_import_path ] ].each do |verb, path|
      send(verb, path)
      assert_redirected_to new_session_path, "#{verb.upcase} #{path} must not be reachable"
    end
  end

  test "the profile offers it after the export, as one control and no sentence" do
    get profile_path

    headings = css_select(".section-rule span:first-child").map(&:text)
    assert_operator headings.index("Import from backup"), :>, headings.index("Export my data")
    assert_select "#import .meta", 0
    assert_select "#import input[type=file][name=?]", "berry_import[file]"
    assert_select "#import input[type=file][accept]", 0, "an extension with no registered type can grey the file out on an iPhone"
    assert_select "#import label.pill", text: /Choose a backup file/
    assert_no_match(/\.berry|berry file/i, css_select("#import").text, "nobody knows what that is")
  end

  # ---- choosing a file -----------------------------------------------------

  test "a file is read when it is chosen, and what it holds is shown before anything is asked for" do
    assert_difference -> { ActiveStorage::Blob.count }, 1 do
      choose
    end
    assert_redirected_to berry_import_path
    follow_redirect!

    assert_select ".import__who", text: "Mia Molvik"
    assert_select ".import__line", text: /Readings from 28 Sep 2026 to 29 Sep 2026\./
    assert_select ".import__line", text: /2 readings, 1 treatment, 1 visit, 1 report, 1 experiment and 2 Therapy changes\./
    assert_select ".import__effect", text: /It replaces your details and photo, your tags, questions, visits and reports/
    assert_select ".import__effect", text: /It keeps every reading, treatment and loop number you already have here\./
    assert_select ".import__effect", text: /It does not touch your app, how it connects, your passkeys or your follower links\./
    assert_select "input[name=confirm][placeholder=REPLACE]"
    assert_select "[data-controller=webauthn] button", text: "Replace with this backup"
    assert_select "label", text: /Choose another/
    assert_select "form.button_to button", text: "Cancel"
    assert_no_match(/\.berry|berry file/i, css_select(".card").text)
  end

  test "choosing is not agreeing: nothing is replaced until the word and the passkey" do
    before = table_counts.except("active_storage_blobs", "active_storage_attachments")

    choose

    assert_equal before, table_counts.except("active_storage_blobs", "active_storage_attachments")
    assert_equal "Newcomer Nilsen", @user.reload.name
    assert_no_enqueued_jobs only: BerryRestoreJob
  end

  test "a file that cannot be used is refused where it was chosen, and costs no passkey" do
    @lines.find { it["t"] == "treatment" }["kind"] = "teleport"
    number = @lines.index { it["t"] == "treatment" } + 1
    before = table_counts

    choose

    assert_redirected_to profile_path(anchor: "import")
    follow_redirect!
    assert_select "#import .field-error", text: "This backup has something Diaberry cannot use in it (treatment, line #{number})."
    assert_select "#import input[type=file]", 1, "it can be chosen again"
    assert_select "button", text: "Replace with this backup", count: 0
    assert_equal 0, ActiveStorage::Blob.count, "a refused file never lands on the disk"
    assert_equal before, table_counts
    assert_nil session[BerryImportController::STAGED]
  end

  test "something that is not a backup, and a newer one, say so in their own words" do
    Tempfile.create([ "notes", ".txt" ]) do |notes|
      notes.write("date,time,glucose\n2026-09-01,07:30,6.7\n")
      notes.flush
      choose(Rack::Test::UploadedFile.new(notes.path, "text/plain"))
    end
    follow_redirect!
    assert_select "#import .field-error", text: "That is not a Diaberry backup file."

    @lines.first["format"] = 2
    choose
    follow_redirect!
    assert_select "#import .field-error", text: /made by a newer Diaberry/

    post berry_import_path
    follow_redirect!
    assert_select "#import .field-error", text: "That is not a Diaberry backup file."
  end

  test "a refused file leaves an earlier choice where it was" do
    choose
    staged = session[BerryImportController::STAGED]["blob"]
    @lines.find { it["t"] == "reading" }["value_mgdl"] = 6.7

    choose

    assert_redirected_to profile_path(anchor: "import")
    assert_equal staged, session[BerryImportController::STAGED]["blob"]
  end

  test "choosing another replaces the first and lets it go" do
    choose
    first = session[BerryImportController::STAGED]["blob"]

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { choose }

    assert_not_equal first, session[BerryImportController::STAGED]["blob"]
  end

  test "a file can be chosen a few times a minute and then not" do
    6.times { choose(backup([ @lines.first ])) }

    choose(backup([ @lines.first ]))

    assert_redirected_to profile_path(anchor: "import")
    follow_redirect!
    assert_select "#import .field-error", text: "Too many tries. Give it a minute."
  end

  test "cancelling lets the file go and puts the profile back as it was" do
    choose

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { delete berry_import_path }

    assert_redirected_to profile_path(anchor: "import")
    assert_nil session[BerryImportController::STAGED]
    follow_redirect!
    assert_select "#import input[type=file]"
  end

  test "the profile says so when a file is waiting, and when one is being put back" do
    choose
    get profile_path
    assert_select "#import a", text: "Open it"
    assert_select "#import input[type=file]", 0

    agree
    get profile_path
    assert_select "#import a", text: "See how it is going"
  end

  # ---- agreeing ----------------------------------------------------------------

  test "without the passkey it is refused inside the page that asked, and nothing is queued" do
    choose

    patch berry_import_path, params: { confirm: "REPLACE" }

    assert_redirected_to berry_import_path
    follow_redirect!
    assert_select ".field-error[role=alert]:not([hidden])", text: "That needs your passkey. Try it again and confirm with your device."
    assert_no_enqueued_jobs only: BerryRestoreJob
    assert_equal "Newcomer Nilsen", @user.reload.name
  end

  test "a passkey this account never registered is told so" do
    choose

    agree(credential: stranger_assertion)
    follow_redirect!

    assert_select ".field-error[role=alert]:not([hidden])", text: "That passkey is not registered here. Use the one you signed in with."
    assert_no_enqueued_jobs only: BerryRestoreJob
  end

  test "the passkey without the word is not enough" do
    choose

    agree(word: "replace it")
    follow_redirect!

    assert_select ".field-error[role=alert]:not([hidden])", text: "Type REPLACE to confirm."
    assert_no_enqueued_jobs only: BerryRestoreJob
    assert_equal "Newcomer Nilsen", @user.reload.name
  end

  test "the word, in any case and with spaces around it, is enough with the passkey" do
    choose

    assert_enqueued_with(job: BerryRestoreJob) { agree(word: " REPLACE ") }

    assert_redirected_to berry_import_path
  end

  test "agreeing starts it at once, and the page follows it" do
    choose
    agree
    follow_redirect!

    assert Berry::Restore.running?, "running before a worker has the job"
    assert_select ".import__who", text: "Bringing your history across."
    assert_select ".meta", text: "Reading your backup."
    assert_select "turbo-frame#berry-import[src=?]", progress_berry_import_path
    assert_select "svg.bar-svg"
  end

  test "there is nothing to agree to when no file was chosen" do
    agree

    assert_redirected_to profile_path(anchor: "import")
    assert_no_enqueued_jobs only: BerryRestoreJob
  end

  test "a file that has gone by the time it is agreed to says so" do
    choose
    ActiveStorage::Blob.where(filename: "diaberry.berry").delete_all

    agree

    assert_redirected_to profile_path(anchor: "import")
    follow_redirect!
    assert_select "#import .field-error", text: "That backup file is no longer here. Choose it again."
    assert_nil session[BerryImportController::STAGED]
  end

  # ---- what it does ---------------------------------------------------------------

  test "it replaces what was written, keeps every reading, and leaves the account's doors alone" do
    webauthn_id = @user.webauthn_id
    passkeys = @user.passkeys.pluck(:id)
    choose
    agree
    perform_enqueued_jobs(only: BerryRestoreJob)

    @user.reload
    assert_equal "Mia Molvik", @user.name
    assert_equal "mmol", @user.units
    assert_equal "Europe/Oslo", @user.timezone
    assert_equal [ "Sick" ], Tag.pluck(:name), "the seeded library is the file's tags now"
    assert_equal 3, GlucoseReading.count, "the account's own reading and the file's two"
    assert GlucoseReading.exists?(source_uid: "sgv-own"), "a reading that was here is here"

    assert_equal [ "loop", "default", webauthn_id ], [ @user.aid_app, @user.source_mode, @user.webauthn_id ]
    assert_equal passkeys, @user.passkeys.pluck(:id)
    assert UploadCredential.exists?(@credential.id)
    assert Share.exists?(@share.id)
    assert_equal 1, Share.count

    get profile_path
    assert_response :success, "still signed in"
  end

  test "when it is over the page says so once, and the file is forgotten" do
    choose
    agree
    perform_enqueued_jobs(only: BerryRestoreJob)

    get berry_import_path
    assert_response :success
    assert_select ".import__who", text: "Your backup is in."
    assert_select "a", text: "Open your diary"
    assert_select "[data-poll-stop]"
    assert_select "turbo-frame[src]", 0, "nothing more to ask"
    assert_nil session[BerryImportController::STAGED]
    assert_equal 0, ActiveStorage::Blob.where(filename: "diaberry.berry").count

    get berry_import_path
    assert_redirected_to profile_path(anchor: "import")
  end

  test "the polled frame answers with a frame that does not point at itself" do
    choose
    agree

    get progress_berry_import_path

    assert_response :success
    assert_select "turbo-frame#berry-import"
    assert_select "turbo-frame[src]", 0, "a reload whose frame carries its own src is refused by Turbo"
    assert_select ".meta", text: "Reading your backup."
  end

  test "both screens say the same about the same restore" do
    choose
    agree
    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "running", phase: "filing", done: 500, total: 1000, at: Time.current.to_f })

    get progress_berry_import_path
    assert_select ".meta", text: Berry::Beats.sentence({ phase: "filing" })
    assert_equal 47, Berry::Beats.percent({ phase: "filing", done: 500, total: 1000 })
  end

  # ---- when it does not go well ------------------------------------------------------

  test "a minute of silence takes the bar away" do
    choose
    agree
    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "running", phase: "refiling", done: 0, total: 0, at: 61.seconds.ago.to_f })

    get progress_berry_import_path

    assert_select ".import__who", text: "Your history is taking a while."
    assert_select "svg.bar-svg", 0
  end

  test "a restore that stopped says why, and can be run again without asking for the passkey twice" do
    choose
    agree
    Berry::Restore.fail!

    get berry_import_path
    assert_select ".import__who", text: "Your history did not come across."
    assert_select ".meta", text: "Bringing your history across did not finish. It is safe to try again."
    assert_select "button", text: "Try again"
    assert_select "button", text: "Cancel"
    assert_select "[data-poll-stop]"

    assert_enqueued_with(job: BerryRestoreJob) { post retry_berry_import_path }

    assert_redirected_to berry_import_path
    assert Berry::Restore.running?
  end

  test "one that went quiet for ten minutes is told as stopped, with the same way on" do
    choose
    agree
    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "running", phase: "filing", done: 1, total: 9, at: 11.minutes.ago.to_f })

    get berry_import_path

    assert_select ".import__who", text: "Your history did not come across."
    assert_select "button", text: "Try again"
  end

  test "trying again is for a restore that was agreed to, not for a file that was only chosen" do
    choose

    assert_no_enqueued_jobs(only: BerryRestoreJob) do
      post retry_berry_import_path
      assert_redirected_to berry_import_path
    end
    follow_redirect!
    assert_select "input[name=confirm]", 1, "still at the receipt, still to be agreed to"
  end

  test "another file cannot be chosen while one is being put back" do
    choose
    agree
    blobs = ActiveStorage::Blob.count

    choose

    assert_redirected_to berry_import_path
    assert_equal blobs, ActiveStorage::Blob.count
  end

  test "cancelling after a failure lets the file go" do
    choose
    agree
    Berry::Restore.fail!

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { delete berry_import_path }

    assert_redirected_to profile_path(anchor: "import")
    get berry_import_path
    assert_redirected_to profile_path(anchor: "import")
  end

  # The same staging a person who had opened the profile in two tabs would make.
  test "a restore that is running shows its progress even where no file was chosen here" do
    Rails.cache.write(Berry::Restore::PROGRESS_KEY, { state: "running", phase: "writing", done: 0, total: 0, at: Time.current.to_f })

    get berry_import_path

    assert_response :success
    assert_select ".meta", text: "Putting back what you wrote."
  end

  # ---- a locked backup (SPEC §8.12.7) ----------------------------------------------
  #
  # Locked by the real age, the way the download locks it, so these skip where
  # there is none. Everything about what happens after the password is the same
  # restore as above: the password is spent on opening, and nothing keeps it.

  LOCK = "the password it was locked with".freeze

  def need_age!
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
  end

  def locked_backup(lines = @lines, password: LOCK)
    @uploads ||= []
    path = Rails.root.join("tmp", "import-#{SecureRandom.hex(4)}.berry").to_s
    File.open(path, "wb") { |file| Berry::Lock.seal(password, to: file) { it.write(berry_source(lines).string) } }
    @uploads << path
    Rack::Test::UploadedFile.new(path, "application/octet-stream")
  end

  def unlock(password = LOCK)
    post unlock_berry_import_path, params: { lock: { password: password } }
  end

  def staged = session[BerryImportController::STAGED]

  test "an old backup, one that was never locked, is taken exactly as it always was" do
    choose

    assert_redirected_to berry_import_path
    assert_not staged.key?("locked")
    follow_redirect!
    assert_select ".import__who", text: "Mia Molvik"
    assert_select "input[name='lock[password]']", 0, "nothing to unlock"
    agree
    perform_enqueued_jobs(only: BerryRestoreJob)
    assert_equal "Mia Molvik", @user.reload.name
  end

  test "a locked backup asks for its password, and says nothing of what is in it" do
    need_age!
    assert_difference -> { ActiveStorage::Blob.count }, 1 do
      choose(locked_backup)
    end

    assert_redirected_to berry_import_path
    assert staged["locked"]
    assert_not staged.key?("summary"), "nothing is known about it yet"
    follow_redirect!
    assert_select ".import__who", text: "This backup is locked"
    assert_select ".import__line", text: "Type the password you chose when you downloaded it."
    assert_select "input[type=password][name='lock[password]']"
    assert_select "input[type=submit][value=Unlock]"
    assert_select "button", text: "Replace with this backup", count: 0
    assert_select "label", text: /Choose another/
    assert_select "form.button_to button", text: "Cancel"
    # One row of three pills, Unlock riding on the password's form because the
    # other two are forms of their own.
    assert_select ".import-confirm .row input.pill.pill--primary[type=submit][value=Unlock][form=berry-unlock]"
    assert_select ".import-confirm .row label.pill", text: /Choose another/
    assert_select ".import-confirm .row form.button_to button.pill", text: "Cancel"
    assert_select "form#berry-unlock input[type=password][name='lock[password]']"
    assert_no_match(/Mia Molvik|readings/i, css_select(".card").text)
  end

  test "what is kept for a locked backup is the file as it came, which nobody can read" do
    need_age!
    choose(locked_backup)

    kept = ActiveStorage::Blob.find_signed(staged["blob"]).download
    assert_equal Berry::Lock::MARKER, kept.byteslice(0, 22)
    assert_not_includes kept, "Mia Molvik"
  end

  test "the right password opens it, and the receipt is the one any backup has" do
    need_age!
    choose(locked_backup)
    locked_id = staged["blob"]

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { unlock }

    assert_redirected_to berry_import_path
    assert_not_equal locked_id, staged["blob"], "the plain copy is what is kept from here"
    assert_not staged.key?("locked")
    assert_equal false, staged["asked"]
    follow_redirect!
    assert_select ".import__who", text: "Mia Molvik"
    assert_select ".import__line", text: /Readings from 28 Sep 2026 to 29 Sep 2026\./
    assert_select "input[name=confirm][placeholder=REPLACE]"
    assert_select "[data-controller=webauthn] button", text: "Replace with this backup"
    assert_equal Zlib.gzip("").byteslice(0, 2), ActiveStorage::Blob.find_signed(staged["blob"]).download.byteslice(0, 2)
  end

  test "after the password it is the same two proofs and the same restore, and no password is asked for again" do
    need_age!
    choose(locked_backup)
    unlock
    agree
    assert_nothing_raised { perform_enqueued_jobs(only: BerryRestoreJob) }

    assert_equal "done", Berry::Restore.progress[:state]
    @user.reload
    assert_equal "Mia Molvik", @user.name
    assert GlucoseReading.exists?(source_uid: "sgv-own"), "a reading that was here is here"
    assert_equal 3, GlucoseReading.count
  end

  test "a wrong password says so, changes nothing, and leaves the locked file where it was" do
    need_age!
    choose(locked_backup)
    locked_id = staged["blob"]
    before = table_counts

    unlock("not the password it was locked with")

    assert_redirected_to berry_import_path
    follow_redirect!
    assert_select ".field-error[role=alert]", text: "That is not the password for this backup. Nothing was changed."
    assert_select "input[name='lock[password]']"
    assert_equal locked_id, staged["blob"]
    assert staged["locked"]
    assert_equal before, table_counts
    assert_equal "Newcomer Nilsen", @user.reload.name
    assert_no_enqueued_jobs only: BerryRestoreJob

    unlock
    assert_not staged.key?("locked"), "and the right one still opens it"
  end

  test "it cannot be agreed to while it is locked, whatever is posted" do
    need_age!
    choose(locked_backup)

    agree

    assert_redirected_to berry_import_path
    assert_no_enqueued_jobs only: BerryRestoreJob
    assert_equal "Newcomer Nilsen", @user.reload.name
    post retry_berry_import_path
    assert_no_enqueued_jobs only: BerryRestoreJob
  end

  test "no copy of the plain text is left in the temporary directory" do
    need_age!
    choose(locked_backup)
    # A directory of its own: the shared one is busy with other tests, which run
    # in parallel.
    Dir.mktmpdir("berry-import-tmp") do |own|
      with_env("TMPDIR" => own) do
        unlock("not the password it was locked with")
        unlock
      end

      assert_empty Dir[File.join(own, "diaberry-unlocked*")]
    end
  end

  test "a locked file that opens into something that is not a backup is refused and let go" do
    need_age!
    choose(locked_backup([ { "t" => "something else" } ]))

    unlock

    assert_redirected_to profile_path(anchor: "import")
    follow_redirect!
    assert_select "#import .field-error", text: "That is not a Diaberry backup file."
    assert_nil staged
    assert_select "#import input[type=file]"
  end

  test "a locked file with a line the database would turn away is refused as a plain one is" do
    need_age!
    @lines.find { it["t"] == "treatment" }["kind"] = "teleport"
    number = @lines.index { it["t"] == "treatment" } + 1
    choose(locked_backup)

    unlock

    follow_redirect!
    assert_select "#import .field-error", text: "This backup has something Diaberry cannot use in it (treatment, line #{number})."
    assert_nil staged
  end

  test "a file locked to a key and not to a password says it cannot be opened here, and is let go" do
    need_age!
    skip "needs age-keygen" unless system("age-keygen", "-o", Rails.root.join("tmp/lock-test-key.txt").to_s, out: File::NULL, err: File::NULL)
    recipient = File.read(Rails.root.join("tmp/lock-test-key.txt"))[/^# public key: (\S+)/, 1]
    path = Rails.root.join("tmp", "to-a-key-#{SecureRandom.hex(3)}.berry").to_s
    (@uploads ||= []) << path << Rails.root.join("tmp/lock-test-key.txt").to_s
    assert system("age", "-r", recipient, "-o", path, __FILE__)

    choose(Rack::Test::UploadedFile.new(path, "application/octet-stream"))
    assert staged["locked"]
    unlock

    follow_redirect!
    assert_select "#import .field-error", text: "This file is locked, but not with a password, so Diaberry cannot open it."
    assert_nil staged
  end

  test "an age that is not there is said when the file is chosen, not after a password" do
    old = ENV["PATH"]
    need_age!
    file = locked_backup
    ENV["PATH"] = Dir.tmpdir
    Berry::Lock.instance_variable_set(:@available, nil)

    choose(file)

    assert_redirected_to profile_path(anchor: "import")
    follow_redirect!
    assert_select "#import .field-error", text: "This server cannot open locked backups because age is missing from it."
    assert_nil staged
  ensure
    ENV["PATH"] = old
    Berry::Lock.instance_variable_set(:@available, nil)
  end

  test "choosing another file from the password page replaces the locked one and lets it go" do
    need_age!
    choose(locked_backup)
    first = staged["blob"]

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { choose }

    assert_not_equal first, staged["blob"]
    follow_redirect!
    assert_select ".import__who", text: "Mia Molvik"
  end

  test "cancelling from the password page lets the locked file go" do
    need_age!
    choose(locked_backup)

    assert_enqueued_with(job: ActiveStorage::PurgeJob) { delete berry_import_path }

    assert_redirected_to profile_path(anchor: "import")
    assert_nil staged
  end

  test "the profile says a file is waiting while one is locked, as for any other" do
    need_age!
    choose(locked_backup)

    get profile_path

    assert_select "#import a", text: "Open it"
  end

  test "passwords can be tried a few times a minute and then not" do
    need_age!
    choose(locked_backup)
    6.times { unlock("not the password it was locked with") }

    unlock

    assert_redirected_to berry_import_path
    follow_redirect!
    assert_select ".field-error", text: "Too many tries. Give it a minute."
    assert staged["locked"], "even the right one waits"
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
    assert_not_includes flash.to_h.to_s, secret
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  test "the locked backup's address is not reachable without a session" do
    delete session_path

    post unlock_berry_import_path, params: { lock: { password: LOCK } }

    assert_redirected_to new_session_path
  end

  test "there is nothing to unlock when nothing was chosen, or when the file is not locked" do
    post unlock_berry_import_path, params: { lock: { password: LOCK } }
    assert_redirected_to profile_path(anchor: "import")

    choose
    post unlock_berry_import_path, params: { lock: { password: LOCK } }
    assert_redirected_to berry_import_path
    assert_nil flash[:import_error]
  end
end
