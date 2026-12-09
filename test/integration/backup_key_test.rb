require "test_helper"
require "tmpdir"

# The screen that makes the nightly backup's key on a host with no terminal and
# shows its private half once (SPEC §13.3). What matters is what the server
# never does with that half: keep it, log it, or let a stale page stand in for
# a fresh one.
class BackupKeyTest < ActionDispatch::IntegrationTest
  PUBLIC = "age1pq1#{"q" * 120}".freeze
  PRIVATE = "AGE-SECRET-KEY-PQ-1#{"Z" * 40}".freeze

  setup do
    @railway_was = ENV["RAILWAY_PROJECT_ID"]
    ENV["RAILWAY_PROJECT_ID"] = "0f3a-test"
    # Its own padlock file: the suite runs in parallel, and a key kept by one
    # test must not be there for another.
    @dir = Pathname(Dir.mktmpdir("diaberry-backup-key"))
    @recipient_was = Rails.configuration.x.copies.recipient_path
    Rails.configuration.x.copies.recipient_path = @dir.join("backup_recipient")
    @swapped = []
    # One entry for every pair the screen asked for. A swapped method runs with
    # the class as `self`, so the block closes over a local, not an ivar.
    made = @made = []
    swap(Backup::Recipient, :generate) do |**|
      made << :pair
      Backup::Recipient::Keypair.new(PRIVATE, PUBLIC)
    end
  end

  teardown do
    ENV["RAILWAY_PROJECT_ID"] = @railway_was
    @swapped.reverse_each { |target, name, original| target.define_singleton_method(name, original) }
    Rails.configuration.x.copies.recipient_path = @recipient_was
    FileUtils.remove_entry(@dir)
  end

  # Replaces a class's method for one test and puts it back afterwards. (There
  # is no minitest/mock in this suite; see test/integration/profile_test.rb.)
  def swap(target, name, &implementation)
    @swapped << [ target, name, target.method(name) ]
    target.define_singleton_method(name, &implementation)
  end

  def sign_in
    create_user_with_passkey(timezone: "UTC")
    sign_in_with_passkey
  end

  def token = css_select("input[name=public_key]").first["value"]

  def logged
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  test "it is not there on a host that has a terminal" do
    ENV["RAILWAY_PROJECT_ID"] = nil
    sign_in

    get backup_key_path
    assert_response :not_found
    post backup_key_path, params: { public_key: "anything" }
    assert_response :not_found

    assert_empty @made
  end

  test "a signed-out visitor is shown no key and none is made" do
    get backup_key_path

    assert_response :redirect
    assert_not_includes response.body, PRIVATE
    assert_empty @made
  end

  test "it shows the key, once, and keeps nothing on the server" do
    sign_in

    output = logged { get backup_key_path }

    assert_response :success
    assert_select "h1", text: "Save your backup key."
    assert_includes response.body, PRIVATE
    assert_select ".backup-key__value", text: PRIVATE
    assert_select "[data-controller~=copy][data-copy-text-value=?]", PRIVATE
    assert_select "button[form=backup-key]", text: "I saved it"
    assert_not Backup::Recipient.kept?, "nothing is kept before the person says they saved it"
    assert_not_includes session.to_h.to_s, PRIVATE
    assert_not_includes output, PRIVATE
  end

  test "the page is never stored, by the browser or by Turbo" do
    sign_in

    get backup_key_path

    assert_includes response.headers["Cache-Control"], "no-store"
    assert_select "meta[name=turbo-cache-control][content=no-cache]"
  end

  test "the key is only to be copied: there is no file to download" do
    sign_in

    get backup_key_path

    assert_select "a[download]", count: 0
    assert_select "a[href^='data:']", count: 0
    assert_select ".connect-field__box button[data-action=?]", "copy#copy", text: "Copy"
  end

  # The page cannot know the key was pasted anywhere, only that it was copied; and
  # a key that was never copied is a backup that can never be opened. The waiting
  # is the copy controller's (`next`): Copy, or the person copying the selected key.
  # Dots, like any password field: the key is copied, not read. The plaintext is
  # on the page either way (hidden), so a person can still reveal it, and Copy
  # failing reveals it by itself.
  test "the key is shown as dots, with the eye to reveal it" do
    sign_in

    get backup_key_path

    assert_select "[data-reveal-target=masked]", text: /\A•+\z/
    assert_select "[data-reveal-target=plain][hidden]", text: PRIVATE
    assert_select "button[data-action=?][aria-label=?]", "reveal#show", "Show the key"
    assert_select ".onboard__card[data-controller=?][data-action=?]", "copy reveal",
                  "copy->copy#copied copy:failed->reveal#show"
  end

  test "I saved it waits, greyed, until the key has been copied" do
    sign_in

    get backup_key_path

    assert_select "button[form=backup-key][disabled][data-copy-target=next]", text: "I saved it"
    assert_select ".onboard__card[data-controller~=copy][data-action*=?]", "copy->copy#copied"
    assert_select "button[data-action=?]", "copy#copy", text: "Copy"
  end

  test "it is drawn as a step of the wizard, with the button where Continue sits" do
    sign_in

    get backup_key_path(first: 1)

    assert_select ".onboard > .onboard__inner > .berry-mark svg.berry-ring", count: 1
    assert_select ".onboard__card .onboard__step .onboard__head h1", text: "Save your backup key."
    assert_select ".onboard__foot > .onboard__foot-right button[form=backup-key]", text: "I saved it"
    assert_select ".onboard__foot a, .onboard__foot form button.link-button", count: 0, message: "no Back and no Not now"
  end

  test "it tells the person to keep the key in a password manager, and names two" do
    sign_in

    get backup_key_path

    assert_select ".onboard__head p", text: /password manager, like 1Password or Proton Pass/
    assert_select ".onboard__head h1", count: 1
    assert_select ".onboard__head p", count: 1
  end

  test "pressing I saved it keeps the padlock, makes the first backup and goes on to the profile" do
    sign_in
    get backup_key_path

    assert_enqueued_with(job: NightlyBackupJob) do
      post backup_key_path, params: { public_key: token }
    end

    assert_redirected_to profile_path
    assert_equal PUBLIC, Backup::Recipient.read
    assert_equal "Backups are on. The first copy is being made now.", flash[:notice]
  end

  test "from the wizard it goes on to the setup screen" do
    sign_in
    get backup_key_path(first: 1)
    assert_select "input[name=first][value=?]", "1"

    post backup_key_path, params: { public_key: token, first: 1 }

    assert_redirected_to onboarding_path(step: "setup")
    assert Backup::Recipient.kept?
  end

  test "a padlock this page did not make is refused, and the person is shown a fresh key" do
    sign_in
    get backup_key_path

    post backup_key_path, params: { public_key: "age1pq1#{"p" * 120}" }

    assert_redirected_to backup_key_path
    assert_not Backup::Recipient.kept?
    follow_redirect!
    assert_select ".notice--alert", text: /new key/
  end

  test "a page left open for more than an hour is stale" do
    sign_in
    get backup_key_path
    stale = token

    travel 61.minutes do
      post backup_key_path, params: { public_key: stale }
    end

    assert_redirected_to backup_key_path
    assert_not Backup::Recipient.kept?
  end

  test "pressing it twice changes nothing the second time" do
    sign_in
    get backup_key_path
    key = token
    post backup_key_path, params: { public_key: key }

    assert_no_enqueued_jobs(only: NightlyBackupJob) do
      post backup_key_path, params: { public_key: key }
    end

    assert_redirected_to profile_path
    assert_equal PUBLIC, Backup::Recipient.read
  end

  test "with a key already kept the screen is gone, and no new key is made" do
    Backup::Recipient.keep!(PUBLIC)
    sign_in

    get backup_key_path
    assert_redirected_to profile_path
    get backup_key_path(first: 1)
    assert_redirected_to onboarding_path(step: "setup")

    assert_empty @made
  end

  test "when age-keygen will not run it says so, and offers a second try and the one way on" do
    swap(Backup::Recipient, :generate) { |**| raise Backup::Recipient::Unavailable }
    sign_in

    get backup_key_path(first: 1)

    assert_response :success
    assert_select "h1", text: "We couldn't make your backup key."
    assert_select "a.pill--primary[href=?]", backup_key_path(first: 1), text: "Try again"
    assert_select "a.link-button[href=?]", onboarding_path(step: "setup"), text: "Continue without a key"
    assert_select "button", text: "I saved it", count: 0
  end

  test "a new account on a host with no terminal is sent to make its key before the setup screen" do
    onboard!

    assert_redirected_to backup_key_path(first: 1)
  end

  test "a new account anywhere else goes straight to the setup screen" do
    ENV["RAILWAY_PROJECT_ID"] = nil

    onboard!

    assert_redirected_to onboarding_path(step: "setup")
  end

  test "a new account with a key already kept goes straight to the setup screen" do
    Backup::Recipient.keep!(PUBLIC)

    onboard!

    assert_redirected_to onboarding_path(step: "setup")
  end

  # ---- Profile on a host with no terminal (SPEC §8.8 item 7) ----------------

  # An archive the night's job made, `ago` ago, in a directory of its own so
  # the page reads that and never the real one.
  def with_backups(archive_ago: nil)
    backups = @dir.join("backups").tap(&:mkpath)
    if archive_ago
      file = backups.join("diaberry-2026-12-09.tar.age").tap { it.write("x") }
      File.utime(Time.now - archive_ago, Time.now - archive_ago, file)
    end
    with_copies_in(snapshots: @dir.join("none"), backups: backups) { yield }
  end

  def keep_key(ago:)
    Backup::Recipient.keep!(PUBLIC)
    File.utime(Time.now - ago, Time.now - ago, Backup::Recipient.path)
  end

  test "Profile with no key yet offers to make one, in its own words and with a button" do
    sign_in

    with_backups do
      get profile_path
    end

    assert_select ".backup-notice__title", text: "Your diary isn't backed up yet"
    assert_select ".backup-notice__body", text: "Make a backup key and Diaberry starts keeping copies."
    assert_select ".backup-notice a.pill--primary[href=?][data-turbo-prefetch=false]", backup_key_path, text: "Make a backup key"
    assert_select ".backup-notice button", text: "Close"
    assert_no_match(/diaberry-backup/, css_select(".backup-notice").text)
    assert_select ".meta", text: "No backup yet. Make a backup key to start them."
  end

  test "the card's button leads to the key screen, which then sends the person back to Profile" do
    sign_in

    with_backups { get profile_path }
    get css_select(".backup-notice a.pill--primary").first["href"]

    assert_response :success
    assert_select "h1", text: "Save your backup key."
    post backup_key_path, params: { public_key: token }
    assert_redirected_to profile_path
  end

  test "a key kept a moment ago and no backup yet is a first one on its way, with no card" do
    sign_in
    keep_key(ago: 1.hour)

    with_backups { get profile_path }

    assert_select ".backup-notice", count: 0
  end

  test "a key kept days ago and still no backup says so, with no button" do
    sign_in
    keep_key(ago: 4.days)

    with_backups { get profile_path }

    assert_select ".backup-notice__title", text: "Backups aren't working"
    assert_select ".backup-notice__body", text: "No copy has been made yet. Your disk may be full."
    assert_select ".backup-notice a", count: 0
    assert_select ".meta", text: "No backup yet. Your disk may be full."
  end

  test "backups that stopped say the disk may be full" do
    sign_in
    keep_key(ago: 30.days)

    with_backups(archive_ago: 5.days) { get profile_path }

    assert_select ".backup-notice__title", text: "Backups have stopped"
    assert_select ".backup-notice__body", text: /\AThe last one was made on .+\. Your disk may be full\.\z/
    assert_select ".backup-notice a", count: 0
  end

  test "a fresh backup has no card and the line says it was made, post-quantum or not" do
    sign_in
    keep_key(ago: 3.days)

    with_backups(archive_ago: 2.hours) { get profile_path }

    assert_select ".backup-notice", count: 0
    assert_select ".meta", text: /\ABackup made /
  end

  test "Profile on a host that has a terminal says nothing of the key screen" do
    ENV["RAILWAY_PROJECT_ID"] = nil
    sign_in

    with_backups { get profile_path }

    assert_select ".backup-notice", count: 0
    assert_select "a[href=?]", backup_key_path, count: 0
  end
end
