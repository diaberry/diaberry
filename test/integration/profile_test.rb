require "test_helper"
require_relative "../support/age_archives"
require "tmpdir"

class ProfileTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    travel_to Time.utc(2026, 8, 21, 12)
    seed_a_day(Current.today - 1)
  end

  teardown { travel_back }

  ICON = Rails.root.join("app/assets/images/icon-192.png")

  def upload(path = ICON, type: "image/png")
    Rack::Test::UploadedFile.new(path, type)
  end

  # There was no way to take a photo off again: once chosen it was permanent.
  test "a photo can be removed, and the initials come back" do
    @user.avatar.attach(io: File.open(ICON), filename: "icon.png", content_type: "image/png")
    assert @user.reload.avatar.attached?

    patch profile_path, params: { user: { remove_avatar: "1" } }

    assert_redirected_to profile_path
    assert_not @user.reload.avatar.attached?
    follow_redirect!
    assert_select "img.photo--72", 0
  end

  # The circle offers one thing at a time and says which: a photo to add when
  # there is none, and the way off the one there is. Swapping is remove, then
  # add — which is why there is never a file field and a remove button at once.
  test "the circle offers a photo, or the way off one" do
    get profile_path

    assert_select ".avatar-field__remove", 0
    assert_select ".avatar-field__label input[type=file]", 1
    assert_select ".avatar-field__overlay", text: "Add photo"
    assert_select ".avatar-field__hint", text: "Add photo"

    @user.avatar.attach(io: File.open(ICON), filename: "icon.png", content_type: "image/png")

    get profile_path

    assert_select "button.avatar-field__remove[aria-label=?]", "Remove your photo"
    assert_select ".avatar-field__label input[type=file]", 0
    assert_select ".avatar-field__overlay", text: "Remove photo"
    assert_select ".avatar-field__hint", text: "Remove photo"
  end

  # Picking a value is the save, like every other setting on this page. The
  # button was a second way to do the same thing (SPEC §8.8.2).
  test "the target range has no Save button" do
    get profile_path

    assert_select "select[name='user[low_display]'][data-action*=?]", "auto-submit#submit"
    assert_select "select[name='user[high_display]'][data-action*=?]", "auto-submit#submit"

    form = css_select("form").find { it.css("select[name='user[low_display]']").any? }
    assert_empty form.css("input[type=submit]"), "the range still has a Save"
    # The two date popovers keep theirs: a half-typed date is not a date.
    assert_select "input[type=submit][value=Save]", 2
  end

  # A phone JPEG is commonly 5-15 MB, so the old five-megabyte wall refused
  # ordinary photos. What is stored is the downscale, not what was sent.
  test "an uploaded photo is stored as the small square, not the original" do
    skip "libvips is not installed on this machine" unless Avatar.resizes?

    patch profile_path, params: { user: { avatar: upload } }

    @user.reload
    assert @user.avatar.attached?
    assert_equal "image/jpeg", @user.avatar.content_type
  end

  def seed_a_day(date, value: 120)
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import((0...1440).step(30).map { |minute|
      { measured_at: midnight + minute.minutes, value_mgdl: value,
        source_uid: "r-#{date}-#{minute}", day: date }
    })
    Treatment.import([ { occurred_at: midnight + 8.hours, day: date, kind: "bolus",
                         insulin: 6.0, source_uid: "b-#{date}" } ])
    DayStat.recompute(date, user: @user)
  end

  # Hands About a status built here, in place of the one it reads from
  # storage/updater, for the length of the block. The two files are the real
  # install's, and a test must neither read nor write them. (No minitest/mock
  # under Minitest 6, and no new gem for one override.)
  #
  # The backups directory is handed over the same way, as `backup:`:
  #   nil      nothing to say (the default), so a test of the update lines stays
  #            a test of the update lines;
  #   :none    no archive, on a copy an updater reports to (an installer install);
  #   a time   the newest archive was made then, as a string;
  #   :read    nothing is handed over: the page reads the backups directory
  #            itself, for a test that has pointed it somewhere (`with_copies_in`).
  # Except for :read, the directory it would read is never touched.
  #
  # `key:` is what the newest archive's header would have said: :classical,
  # :post_quantum, or nothing (SPEC §13.3).
  def about_status(checked_at:, result: "up_to_date", channel: "stable", backup: nil, key: nil)
    status = Updater::Status.new(
      result: result, detail: "", channel: channel, production: true,
      checked_at: checked_at && Time.zone.parse(checked_at), updated_at: Time.utc(2026, 8, 14, 9, 30)
    )
    backups = case backup
    when nil then Backup::Status.new(made_at: nil, updater: false)
    when :none then Backup::Status.new(made_at: nil, updater: status.updater?)
    when :read then nil
    else Backup::Status.new(made_at: Time.zone.parse(backup), updater: status.updater?, key: key)
    end
    original = Updater::Status.method(:read)
    original_backups = Backup::Status.method(:read)
    Updater::Status.define_singleton_method(:read) { |**| status }
    Backup::Status.define_singleton_method(:read) { |**| backups } if backups
    yield
  ensure
    Updater::Status.define_singleton_method(:read, original) if original
    Backup::Status.define_singleton_method(:read, original_backups) if original_backups
  end

  # Exactly the lines of the About block: everything the page marks `.meta`
  # under its heading, which is where it prints them.
  def about_lines
    css_select(".section-rule").find { it.text.squish == "About this app" }
                               .parent.css(".stack .meta").map { it.text.squish }
  end

  # ---- identity --------------------------------------------------------

  test "the profile shows every section" do
    get profile_path

    assert_response :success
    [ "My target range", "The units I use", "My tags", "Where my data comes from",
      "My passkeys", "Export my data", "I need help", "About this app", "Danger zone" ].each do |heading|
      assert_select ".section-rule span", text: heading
    end
    assert_select ".page-title", text: "Mia Molvik"
  end

  # A dev checkout has neither of the files under storage/updater, so About is
  # the edition and the version, and no date: there is no moment to name. The
  # sentences it used to carry about quiet updates were too long for what they
  # said (a maintainer decision). The test environment is not production, which
  # is what makes this a Dev copy and not a Stable one.
  test "with no updater files, About is the edition and the version" do
    get profile_path

    lines = css_select(".meta").map { it.text.squish }
    assert_includes lines, "Dev version #{Diaberry::VERSION}"
    assert_not lines.any? { it.start_with?("Updated") }
    assert_not lines.any? { it.match?(/\A(Last )?[Cc]hecked/) }
    assert_not lines.any? { it.include?("Diaberry #{Diaberry::VERSION}.") }
  end

  # SPEC §8.8 item 7. The three lines of an install something reports to, in
  # order. The status is built here and handed to the page: the files it would
  # read are the real storage/updater's, which a test must not write.
  test "a reporting install shows the edition, the update and the check, in that order" do
    about_status(checked_at: "2026-08-21T04:12:00Z") do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Checked this morning" ], about_lines
    end
  end

  test "a check that has gone quiet says when, as a fact" do
    about_status(checked_at: "2026-08-14T04:12:00Z") do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Last checked on 14 August" ], about_lines
    end
  end

  test "a failed run is the failure sentence, with no Checked line next to it" do
    about_status(checked_at: "2026-08-21T04:12:00Z", result: "update_failed", channel: "edge") do
      get profile_path

      assert_equal [ "Edge version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "This morning's update didn't go through. You're still on #{Diaberry::VERSION} " \
                     "and your data is safe. It tries again tonight. Details: docker logs diaberry" ], about_lines
      assert_not css_select(".meta").any? { it.text.squish.match?(/\A(Last )?[Cc]hecked/) }
      assert_no_match(/[—–]/, about_lines.last, "no dash in the failure sentence")
    end
  end

  # A container started by hand: production, so Stable, and the date the image
  # stamped. No updater has reported, so there is no third line, and that is
  # the tell (docs/guide/operating.md).
  test "a production copy nothing reports to is Stable, with a date and no check" do
    about_status(checked_at: nil, result: nil, channel: nil) do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am" ], about_lines
    end
  end

  # ---- the backup line (SPEC §8.8 item 7) ---------------------------------
  # The clock is 21 August 2026, 12:00 UTC, and the account is on UTC.

  test "on a normal night the backup and the check are one line" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-21T03:30:00Z") do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Backup made this morning (updates checked this morning)" ], about_lines
    end
    about_status(checked_at: "2026-08-20T04:12:00Z", backup: "2026-08-20T03:30:00Z") do
      get profile_path

      assert_equal "Backup made last night (updates checked last night)", about_lines.last
      assert_equal 3, about_lines.size, "the combined line takes the Checked line's place"
    end
  end

  # SPEC §8.8 item 7: a fresh archive locked with a post-quantum key says so,
  # inside the combined line, and nothing else about the line moves.
  test "a post-quantum backup says so, in the combined line" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-20T03:30:00Z", key: :post_quantum) do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Backup made last night with post-quantum encryption (updates checked this morning)" ], about_lines
      assert_select ".backup-notice", count: 0
    end
  end

  test "a post-quantum backup beside a check that is not fresh says so on its own line" do
    about_status(checked_at: "2026-08-14T04:12:00Z", backup: "2026-08-21T03:30:00Z", key: :post_quantum) do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Last checked on 14 August", "Backup made this morning with post-quantum encryption" ], about_lines
    end
  end

  test "a classical or unplaceable key leaves the backup line as it was" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-20T03:30:00Z", key: :classical) do
      get profile_path

      assert_equal "Backup made last night (updates checked this morning)", about_lines.last
      assert_select ".backup-notice", text: /Your backups can be made safer for the future/
    end
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-20T03:30:00Z", key: nil) do
      get profile_path

      assert_equal "Backup made last night (updates checked this morning)", about_lines.last
    end
  end

  test "an old backup does not claim post-quantum encryption, whatever its key" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-14T03:30:00Z", key: :post_quantum) do
      get profile_path

      assert_equal "Last backup made on 14 August", about_lines.last
    end
  end

  # The update lines stand as they always did, and the backup gets its own.
  test "a check that is not fresh leaves its line alone, and the backup follows on its own" do
    about_status(checked_at: "2026-08-14T04:12:00Z", backup: "2026-08-21T03:30:00Z") do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Last checked on 14 August", "Backup made this morning" ], about_lines
    end
  end

  test "a failed run keeps its sentence, and the backup follows on its own" do
    about_status(checked_at: "2026-08-21T04:12:00Z", result: "update_failed", backup: "2026-08-20T03:30:00Z") do
      get profile_path

      lines = about_lines
      assert_equal 4, lines.size
      assert lines[2].start_with?("This morning's update didn't go through."), lines[2]
      assert_equal "Backup made last night", lines[3]
    end
  end

  test "a backup older than three days says when it was made" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-14T03:30:00Z") do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Checked this morning", "Last backup made on 14 August" ], about_lines
    end
  end

  test "an installer install with no archive is told how to start" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: :none) do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Checked this morning",
                     "No backup yet. Run diaberry-backup on the server to start nightly backups." ], about_lines
    end
  end

  # No updater reporting means no diaberry-backup command, and a line that
  # sends the reader to a command that is not there is worse than none.
  test "a copy no updater reports to says nothing of backups until it has an archive" do
    about_status(checked_at: nil, result: nil, channel: nil, backup: :none) do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am" ], about_lines
    end
    about_status(checked_at: nil, result: nil, channel: nil, backup: "2026-08-20T03:30:00Z") do
      get profile_path

      assert_equal [ "Stable version #{Diaberry::VERSION}", "Updated 14 August 2026, 9:30 am",
                     "Backup made last night" ], about_lines
    end
  end

  # The wiring, end to end: the page reads the real backups directory (here a
  # temporary one) through Account::Copies, and only names and times.
  test "About reads the backups directory" do
    Dir.mktmpdir do |dir|
      archive = Pathname(dir).join("diaberry-2026-08-21.tar.age").tap { it.write("x") }
      File.utime(Time.utc(2026, 8, 21, 3, 30), Time.utc(2026, 8, 21, 3, 30), archive)

      with_copies_in(snapshots: Pathname(dir).join("none"), backups: Pathname(dir)) do
        about_status(checked_at: "2026-08-21T04:12:00Z", backup: :read) do
          get profile_path

          assert_equal "Backup made this morning (updates checked this morning)", about_lines.last
          assert_select ".backup-notice", count: 0
        end
      end
    end
  end

  # ---- the card (SPEC §8.8) ---------------------------------------------

  def card_text = css_select(".backup-notice").first.text.squish

  test "no archive on an installer install puts the card first on the page" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: :none) do
      get profile_path

      assert_select ".backup-notice", count: 1
      assert_includes css_select(".view-rise").first.element_children.first["class"], "backup-notice",
                      "above the identity section, before everything"
      assert_select ".backup-notice__title", text: "Nightly backups aren't on yet"
      assert_select ".backup-notice__body",
                    text: "Run diaberry-backup on the server once. It shows a recovery key a single time."
      assert_select ".backup-notice[data-print=hide]"
      assert_select ".backup-notice button", text: "Close"
      assert_select ".backup-notice a", count: 0
      assert_no_match(/[—–]/, card_text)
    end
  end

  test "an old archive puts the card first on the page, with the date" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-18T03:30:00Z") do
      get profile_path

      assert_includes css_select(".view-rise").first.element_children.first["class"], "backup-notice"
      assert_select ".backup-notice__title", text: "Backups have stopped"
      assert_select ".backup-notice__body",
                    text: "The last one was made on 18 August. Run diaberry-backup on the server to see why."
      assert_no_match(/[—–]/, card_text)
    end
  end

  test "fresh backups have no card" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-21T03:30:00Z") do
      get profile_path

      assert_select ".backup-notice", count: 0
    end
  end

  # The card points at a command only an installer install has, in the stopped
  # state too, even though an archive exists.
  test "with no updater reporting there is no card in either state" do
    [ :none, "2026-08-10T03:30:00Z" ].each do |backup|
      about_status(checked_at: nil, result: nil, channel: nil, backup: backup) do
        get profile_path

        assert_select ".backup-notice", count: 0
      end
    end
  end

  # ---- the offer of a post-quantum key (SPEC §13.3) --------------------------

  test "working backups locked with a classical key offer a post-quantum one, in the same card" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-21T03:30:00Z", key: :classical) do
      get profile_path

      assert_select ".backup-notice", count: 1
      assert_includes css_select(".view-rise").first.element_children.first["class"], "backup-notice"
      assert_select ".backup-notice__title", text: "Your backups can be made safer for the future"
      assert_select ".backup-notice__body",
                    text: "Run diaberry-backup --new-key on the server. Older backups still need your old key."
      assert_select ".backup-notice[data-print=hide]"
      assert_select ".backup-notice button", text: "Close"
      assert_select ".backup-notice a", count: 0
      assert_equal 2, css_select(".backup-notice > span").size, "a title and one sub line, never a third text"
      assert_no_match(/[—–]/, card_text)
      assert_select "input[name=kind][value=key]", count: 1, message: "Close says which card it closes"
    end
  end

  test "a post-quantum key, or one that cannot be placed, has no card" do
    [ :post_quantum, nil ].each do |key|
      about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-21T03:30:00Z", key: key) do
        get profile_path

        assert_select ".backup-notice", count: 0, message: key.inspect
      end
    end
  end

  test "the offer is made only where diaberry-backup exists" do
    about_status(checked_at: nil, result: nil, channel: nil, backup: "2026-08-21T03:30:00Z", key: :classical) do
      get profile_path

      assert_select ".backup-notice", count: 0
    end
  end

  test "stopped backups come before the offer, with the warning's own words" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-18T03:30:00Z", key: :classical) do
      get profile_path

      assert_select ".backup-notice", count: 1
      assert_select ".backup-notice__title", text: "Backups have stopped"
      assert_select "input[name=kind]", count: 0
    end
  end

  # Each day the archive is the night's own, so that the backups stay healthy
  # and only the offer's wait is being tested.
  test "closing the offer hides it for a week, then it is back" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-21T03:30:00Z", key: :classical) do
      get profile_path
      assert_select ".backup-notice", count: 1

      delete backup_notice_path, params: { kind: "key" }, headers: { "HTTP_REFERER" => profile_url }

      assert_redirected_to profile_url
      follow_redirect!
      assert_select ".backup-notice", count: 0, message: "closed"
    end

    travel 6.days
    about_status(checked_at: "2026-08-27T04:12:00Z", backup: "2026-08-27T03:30:00Z", key: :classical) do
      get profile_path
      assert_select ".backup-notice", count: 0, message: "still closed on the sixth day"
    end

    travel 2.days
    about_status(checked_at: "2026-08-29T04:12:00Z", backup: "2026-08-29T03:30:00Z", key: :classical) do
      get profile_path
      assert_select ".backup-notice", count: 1, message: "back after the week, and nothing closed it for good"
    end
  end

  test "a Close given to the offer does not silence backups that stop the next day" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: "2026-08-21T03:30:00Z", key: :classical) do
      delete backup_notice_path, params: { kind: "key" }
    end

    about_status(checked_at: "2026-08-25T04:12:00Z", backup: "2026-08-21T03:30:00Z", key: :classical) do
      travel_to Time.utc(2026, 8, 25, 12) do
        get profile_path

        assert_select ".backup-notice__title", text: "Backups have stopped"
      end
    end
  end

  # The wiring, end to end, with no stand-in: the page opens a real archive's
  # first lines, as age wrote them, and offers the key from what they say.
  test "the page reads the kind of key from the archive in the backups directory" do
    Dir.mktmpdir do |dir|
      archive = Pathname(dir).join("diaberry-2026-08-21.tar.age")
      archive.binwrite(AgeArchives::CLASSICAL)
      File.utime(Time.utc(2026, 8, 21, 3, 30), Time.utc(2026, 8, 21, 3, 30), archive)

      with_copies_in(snapshots: Pathname(dir).join("none"), backups: Pathname(dir)) do
        about_status(checked_at: "2026-08-21T04:12:00Z", backup: :read) do
          travel_to Time.utc(2026, 8, 21, 12) do
            get profile_path
            assert_select ".backup-notice__title", text: "Your backups can be made safer for the future"

            archive.binwrite(AgeArchives::POST_QUANTUM)
            File.utime(Time.utc(2026, 8, 21, 3, 30), Time.utc(2026, 8, 21, 3, 30), archive)
            get profile_path
            assert_select ".backup-notice", count: 0, message: "a new key makes the next backup post-quantum, and the offer goes"
          end
        end
      end
    end
  end

  test "the card is Profile's alone" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: :none) do
      [ diary_path, patterns_path, root_path ].each do |path|
        get path

        assert_select ".backup-notice", count: 0
      end
    end
  end

  test "Close hides the card for a week, and then it is back" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: :none) do
      get profile_path
      assert_select ".backup-notice", count: 1

      delete backup_notice_path, headers: { "HTTP_REFERER" => profile_url }

      assert_redirected_to profile_url
      cookie = Array(response.headers["Set-Cookie"]).join("\n")
      assert_match(/^backup_notice=/, cookie)
      assert_match(/httponly/i, cookie)
      assert_match(/samesite=lax/i, cookie)
      follow_redirect!
      assert_select ".backup-notice", count: 0, message: "closed"

      travel 6.days
      get profile_path
      assert_select ".backup-notice", count: 0, message: "still closed on the sixth day"

      travel 2.days
      get profile_path
      assert_select ".backup-notice", count: 1, message: "back after the week, and nothing closed it for good"

      delete backup_notice_path
      get profile_path
      assert_select ".backup-notice", count: 0, message: "closing it again buys another week"
      travel 8.days
      get profile_path
      assert_select ".backup-notice", count: 1
    end
  end

  test "Close with nowhere to go back to lands on the profile" do
    delete backup_notice_path

    assert_redirected_to profile_path
  end

  test "a cookie that is not ours to read shows the card" do
    about_status(checked_at: "2026-08-21T04:12:00Z", backup: :none) do
      cookies[:backup_notice] = "not a signed value"
      get profile_path

      assert_select ".backup-notice", count: 1
    end
  end

  test "the issue form is told the edition About prints for a production copy" do
    about_status(checked_at: nil, result: nil, channel: nil) do
      get profile_path

      form = Rack::Utils.parse_query(URI.parse(css_select(".help-links a").last["href"]).query)
      assert_equal "Stable version #{Diaberry::VERSION}", form["version"]
    end
  end

  # SPEC §8.8 item 6c: the two links out of the app. Pills like the backup
  # chooser's, a new tab, and nothing about this server in either: the reader's
  # browser requests them on a click and the app never does.
  test "I need help carries two pills out, in a new tab, that say nothing about this server" do
    get profile_path

    assert_select ".help-links a.pill.pill--sm", count: 2
    assert_select ".help-links a.link-button", count: 0
    assert_equal "Read the handbook Report a problem", css_select(".help-links").first.text.squish,
                 "exact labels, in that order, with nothing between them"
    assert_select "[data-print=hide] > .help-links", 1, "the heading goes unprinted with them"

    docs, report = css_select(".help-links a")
    assert_equal Help.docs_url, docs["href"]
    assert_equal Help.report_url(screen: "Profile"), report["href"]
    [ docs, report ].each do |link|
      assert_equal "_blank", link["target"]
      assert_equal %w[noopener noreferrer], link["rel"].split.sort
      assert_equal "false", link["data-turbo"]
    end
    assert_select ".help-links svg, .help-links img", count: 0
  end

  test "the help pills are the same pill as the backup chooser, and About no longer holds the links" do
    get profile_path

    chooser = css_select("label.pill").find { it.text.squish == "Choose a backup file" }
    assert_equal chooser["class"].split.sort, css_select(".help-links a").first["class"].split.sort

    about = css_select(".section-rule").find { it.text.squish == "About this app" }.parent
    assert_empty about.css("a[href^=http]"), "nothing under About leads out of the app"
  end

  # SPEC §8.8 item 7: the full text, last on the page, and not a link in it.
  test "About ends with what Diaberry is not, and whose names it uses" do
    get profile_path

    about = css_select(".section-rule").find { it.text.squish == "About this app" }.parent
    notice = about.element_children.last

    assert_includes notice["class"], "about-notice"
    assert_equal [ I18n.t("notices.health"), I18n.t("notices.names") ],
                 notice.css(".about-notice__text").map { it.text.squish }
    assert_empty notice.css("a")
  end

  test "those two are the only links on the profile that leave the app" do
    get profile_path

    outward = css_select("a[href^=http]").map { it["href"] }
    assert_equal [ Help.docs_url, Help.report_url(screen: "Profile") ].sort, outward.sort
  end

  test "the issue form is told the version About prints and the screen, and nothing else" do
    get profile_path

    printed = css_select(".meta").map { it.text.squish }.find { it.match?(/\A(Stable|Edge|Dev) version /) }
    form = Rack::Utils.parse_query(URI.parse(css_select(".help-links a").last["href"]).query)

    assert_equal printed, form["version"]
    assert_equal({ "screen" => "Profile", "template" => "bug_report.yml", "version" => printed }, form)
  end

  # The order SPEC §8.8 gives. Asserted as an order rather than
  # as a set, because "where my data comes from sits under my tags" is the part
  # a stray render call would break without failing anything else.
  test "the sections run in the order SPEC §8.8 gives" do
    get profile_path

    headings = css_select(".section-rule span:first-child").map(&:text)

    assert_equal [ "Diaberry on your phone", "Who's looking out for me", "My target range", "My tags",
                   "Where my data comes from", "The units I use", "The clock I use", "My time zone",
                   "Carbohydrates", "My passkeys", "Devices signed in", "Export my data",
                   "Import from backup", "Danger zone", "I need help", "About this app" ],
                 headings
  end

  # Sharing needs the two doors, and Sidecar has neither: there is nothing to
  # serve a follower from and no address to serve it at. So the section says
  # what would make it possible rather than offering an Add that cannot work
  # (SPEC §8.9).
  test "in Sidecar the sharing section is a single prompt" do
    get profile_path

    assert_select ".section-rule span", text: "Who's looking out for me"
    assert_select ".sharing-prompt", text: /Connect your AID app directly to Diaberry to share your glucose with the people who care about you/
    assert_select ".sharing-prompt a", text: "Manage where my data comes from"
    assert_select "button", text: "Add a person", count: 0
  end

  test "the sharing prompt names the app once one is chosen" do
    @user.update!(aid_app: "androidaps")

    get profile_path

    assert_select ".sharing-prompt", text: /Connect AndroidAPS directly to Diaberry/
  end

  test "the prompt's button opens Manage" do
    get profile_path

    assert_select ".source__panel[hidden]"

    get profile_path(manage: 1)

    assert_select ".source__panel[hidden]", count: 0
    assert_select "#source"
  end

  test "in Default the sharing section is not the Sidecar prompt" do
    UploadCredential.mint!(claimed: true)
    @user.update!(source_mode: "default")

    get profile_path

    assert_select ".sharing-prompt", count: 0
  end

  test "the name is edited in place" do
    patch profile_path, params: { user: { name: "Mia M" } }

    assert_redirected_to profile_path
    assert_equal "Mia M", @user.reload.name
  end

  test "the date of birth is set, changed and cleared" do
    patch profile_path, params: { user: { dob_day: "2", dob_month: "5", dob_year: "1998" } }
    assert_equal Date.new(1998, 5, 2), @user.reload.date_of_birth

    patch profile_path, params: { user: { dob_day: "", dob_month: "", dob_year: "" } }
    assert_nil @user.reload.date_of_birth
  end

  test "a nonsense date of birth is refused and nothing changes" do
    patch profile_path, params: { user: { dob_day: "31", dob_month: "2", dob_year: "2001" } }

    assert_response :unprocessable_entity
    assert_select "#identity-error.field-error", text: /not a date/
    assert_equal Date.new(2001, 3, 14), @user.reload.date_of_birth
  end

  test "when you were diagnosed is saved" do
    patch profile_path, params: { user: { dx_day: "3", dx_month: "11", dx_year: "2019" } }

    assert_equal Date.new(2019, 11, 3), @user.reload.diagnosed_on
    get profile_path
    assert_select ".chip--quiet", text: "diagnosed 3 Nov 2019"
  end

  test "the diagnosed chip offers to fill itself in when it is empty" do
    @user.update!(diagnosed_on: nil)

    get profile_path

    assert_select ".chip--quiet", text: "Add when you were diagnosed"
  end

  test "the age chip counts from the date of birth" do
    get profile_path

    assert_select ".chip--quiet", text: "25 years old"
  end

  # ---- the target range ------------------------------------------------

  test "the range is typed in the reader's unit and stored as mg per dL" do
    patch profile_path, params: { user: { low_display: "4.5", high_display: "9.0" } }

    assert_redirected_to profile_path
    assert_in_delta 81.08, @user.reload.low_mgdl, 0.01
    assert_in_delta 162.16, @user.high_mgdl, 0.01
    assert_equal "4.5", Glucose::Units.format(@user.low_mgdl, units: "mmol")
  end

  test "the range in mg per dL is stored as given" do
    @user.update!(units: "mgdl")

    patch profile_path, params: { user: { low_display: "80", high_display: "160" } }

    assert_in_delta 80.0, @user.reload.low_mgdl, 0.01
    assert_in_delta 160.0, @user.high_mgdl, 0.01
  end

  test "saving the range rebuilds every aggregate" do
    # a day that sits just inside the default range
    GlucoseReading.delete_all
    seed_a_day(Current.today - 1, value: 95)
    assert_in_delta 100.0, DayStat.sole.pct_target, 0.01

    assert_enqueued_with job: RecomputeDayStatsJob do
      # 5.6 mmol/L is 100.9 mg/dL, so 95 falls below the range
      patch profile_path, params: { user: { low_display: "5.6", high_display: "10.0" } }
    end
    assert_match(/worked out again/, flash[:range_note])
    assert_nil flash[:notice], "said under the range, not in the banner at the top"

    perform_enqueued_jobs
    assert_in_delta 100.0, DayStat.sole.pct_low, 0.01, "95 mg/dL is now below range"
    assert_in_delta 100.9, DayStat.sole.range_low_mgdl, 0.1
  end

  test "a range that leaves no room is refused" do
    patch profile_path, params: { user: { low_display: "5.0", high_display: "5.5" } }

    assert_response :unprocessable_entity
    assert_in_delta 70.0, @user.reload.low_mgdl, 0.01
  end

  # A refusal is said under the control it came from. It used to be drawn under
  # the name at the top of the page whatever had been pressed, a long way from a
  # range the person was looking at (SPEC §8.8).
  test "a refused range is said under the range and not under the name" do
    patch profile_path, params: { user: { low_display: "5.0", high_display: "5.5" } }

    assert_response :unprocessable_entity
    assert_select "#range-error.field-error[role=alert]", 1
    assert_select "#identity-error", 0
    assert_select "#units-error, #clock-error, #carbs-error", 0
  end

  test "saving a range says what the controls cannot show, under the range" do
    patch profile_path, params: { user: { low_display: "4.5", high_display: "9.0" } }
    follow_redirect!

    assert_select ".section-note[role=status]", text: "Your numbers are being worked out again."
    assert_select ".notice", 0

    # The next press that changes nothing about the range leaves no trace of it.
    patch profile_path, params: { user: { units: "mgdl" } }
    follow_redirect!

    assert_select ".section-note", 0
  end

  test "putting the default range back when it already is the default says nothing" do
    patch profile_path, params: { user: { reset_range: "1" } }
    follow_redirect!

    assert_nil flash[:range_note]
    assert_select ".section-note", 0
    assert_select ".notice", 0
  end

  # The settings that show their own result say nothing when they save: the chip
  # lights, the toggle turns, the name and the age change where they stand. A
  # line at the top of a long page about something further down was one nobody
  # read (SPEC §8.8).
  test "settings that show their own result save without a word" do
    [
      { name: "Mia M" },
      { dob_day: "2", dob_month: "5", dob_year: "1998" },
      { dx_day: "3", dx_month: "11", dx_year: "2019" },
      { avatar: upload },
      { units: "mgdl" },
      { clock: "24h" },
      { count_carbs: "1" }
    ].each do |change|
      patch profile_path, params: { user: change }

      assert_redirected_to profile_path
      assert flash.to_h.empty?, "#{change.keys.first} said #{flash.to_h.inspect}"
      follow_redirect!
      assert_select ".notice", 0
      assert_select ".section-note", 0
    end
  end

  test "reset puts the clinic default back" do
    patch profile_path, params: { user: { low_display: "4.5", high_display: "9.0" } }

    patch profile_path, params: { user: { reset_range: "1" } }

    assert_in_delta 70.0, @user.reload.low_mgdl, 0.01
    assert_in_delta 180.0, @user.high_mgdl, 0.01
  end

  # The strip draws the wizard's own curve and reads no readings at all, so it
  # looks the same on the first day as on the thousandth. It used to take
  # yesterday, and a yesterday of six readings drew six dots in a huddle at the
  # left edge (a user report, 2026-09-12).
  test "the preview strip is the seeded curve, whatever the account holds" do
    get profile_path
    full = css_select(".range-preview circle").map { it["cx"] }

    GlucoseReading.delete_all
    get profile_path
    empty = css_select(".range-preview circle").map { it["cx"] }

    assert_equal Charts::RangePreview::POINTS, full.length
    assert_equal full, empty
    assert_in_delta 18.0, full.first.to_f, 0.01
    assert_in_delta 532.8, full.last.to_f, 0.01
  end

  # No query behind it either: the section is two dropdowns and a picture. The
  # page still asks the readings table for the loop light's freshness — one
  # MAX on an indexed column — but nothing reads a glucose value any more.
  test "drawing the preview reads no glucose values" do
    plucks = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      sql = payload[:sql].to_s
      plucks << sql if sql.include?("glucose_readings") && sql.include?("value_mgdl")
    end

    get profile_path

    assert_empty plucks, "the profile page read glucose values"
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  # ---- units -----------------------------------------------------------

  test "changing units changes what is read and nothing that is stored" do
    before = GlucoseReading.pluck(:value_mgdl)
    stats = DayStat.sole.attributes.except("updated_at")

    patch profile_path, params: { user: { units: "mgdl" } }

    assert_equal "mgdl", @user.reload.units
    assert_equal before, GlucoseReading.pluck(:value_mgdl)
    assert_equal stats, DayStat.sole.attributes.except("updated_at")
    assert_nil flash[:notice], "the chip lighting is the answer"
    assert_no_enqueued_jobs only: RecomputeDayStatsJob
  end

  test "the range reads back in the new unit" do
    patch profile_path, params: { user: { units: "mgdl" } }

    get profile_path

    # Both ends, off the selects themselves: the line that used to say
    # "most clinics start at 70 to 180 mg/dL" is gone (SPEC §8.8.2).
    assert_select "select[name='user[low_display]'] option[selected][value='70']"
    assert_select "select[name='user[high_display]'] option[selected][value='180']"
  end

  # ---- the clock (SPEC §4.9, §8.8) ---------------------------------------

  test "the clock is two chips, each an example of itself" do
    get profile_path

    assert_select "label.chip[for='clock-12h'][title=?]", "12-hour clock", text: "1:30 pm"
    assert_select "label.chip[for='clock-24h'][title=?]", "24-hour clock", text: "13:30"
    assert_select "label.chip.chip--on[for='clock-12h']"
    assert_select "input[type=radio][name='user[clock]'][value='24h']" \
                  "[data-action='change->auto-submit#submit']"
  end

  test "pressing a clock saves it, and the chip lighting is the whole answer" do
    patch profile_path, params: { user: { clock: "24h" } }

    assert_redirected_to profile_path
    assert_equal "24h", @user.reload.clock
    assert_nil flash[:notice]

    follow_redirect!
    assert_select "label.chip.chip--on[for='clock-24h']"
    assert_select ".notice", 0

    patch profile_path, params: { user: { clock: "12h" } }
    assert_equal "12h", @user.reload.clock
    assert_nil flash[:notice]
  end

  test "a clock that is not one of the two is refused" do
    patch profile_path, params: { user: { clock: "36h" } }

    assert_response :unprocessable_entity
    assert_equal "12h", @user.reload.clock
    assert_select "#clock-error.field-error", 1
    assert_select "#identity-error", 0
  end

  test "a unit that is not one of the two is refused under the units" do
    patch profile_path, params: { user: { units: "kelvin" } }

    assert_response :unprocessable_entity
    assert_equal "mmol", @user.reload.units
    assert_select "#units-error.field-error", 1
    assert_select "#identity-error", 0
  end

  # The profile page carries the script that answers a save that did not get
  # through, with the two sentences it says (SPEC §8.8).
  test "the profile page carries what it says when a save does not get through" do
    get profile_path

    assert_select ".card[data-controller~='save-failure']" \
                  "[data-save-failure-unreachable-value*='Could not reach Diaberry']" \
                  "[data-save-failure-broken-value*='ran into a problem']"
  end

  # Under that sentence the controller draws a link to the issue form. It only
  # reads these two attributes, so the address it is given is the one About has
  # (the version and the screen, nothing else) and the label is the same words
  # (SPEC §8.8 item 7).
  test "the profile page carries the issue form's address for the failure line" do
    get profile_path

    assert_select ".card[data-controller~='save-failure']" \
                  "[data-save-failure-report-url-value=?]" \
                  "[data-save-failure-report-label-value='Report a problem']",
                  Help.report_url(screen: "Profile")
  end

  # ---- passkeys --------------------------------------------------------

  test "a passkey is renamed" do
    patch passkey_path(@user.passkeys.first), params: { passkey: { nickname: "Kitchen iPad" } }

    assert_equal "Kitchen iPad", @user.passkeys.first.reload.nickname
  end

  test "the only passkey offers no way to remove it" do
    get profile_path

    assert_select ".passkey-row .archive-row__remove", 0
  end

  test "with two passkeys either can go, but never the last" do
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Second device")

    get profile_path
    assert_select ".passkey-row .archive-row__remove", 2

    assert_difference "Passkey.count", -1 do
      delete passkey_path(@user.passkeys.first), params: { credential: passkey_proof }
    end

    assert_no_difference "Passkey.count" do
      delete passkey_path(@user.passkeys.first), params: { credential: passkey_proof }
    end
  end

  # ---- export ----------------------------------------------------------

  test "the CSV holds the readings in the reader's own unit" do
    lines = csv_export("readings.csv", span: "14").lines

    assert_response :success
    assert_equal "application/zip", response.media_type
    assert_match(/attachment; filename=.*diaberry-14days/, response.headers["Content-Disposition"])

    # The zone each reading's clock was on, then the exact instant (SPEC §8.8, D16).
    assert_equal "date,time,glucose,unit,timezone,utc\n", lines.first
    assert_equal 49, lines.length, "a header and 48 readings"
    assert_equal "#{Current.today - 1},00:00,6.7,mmol/L,Etc/UTC,#{Current.today - 1}T00:00:00Z",
                 lines.second.strip
  end

  # The file a sheet was built on: the five columns it always had come first,
  # unchanged, and `utc` is only ever added after them.
  test "readings.csv still starts with the five columns it always had" do
    rows = csv_export("readings.csv", span: "14").lines.map { it.chomp.split(",").first(5).join(",") }

    assert_equal "date,time,glucose,unit,timezone", rows.first
    assert_equal "#{Current.today - 1},00:00,6.7,mmol/L,Etc/UTC", rows.second
  end

  # A response that says only Content-Encoding: identity is still gzipped by
  # Rack::Deflater; it is no-transform that stops it. And Rails would print
  # "private" over a hand-set no-store, so this reads the header as sent.
  test "the download is a zip that is never stored and never gzipped again" do
    post csv_export_path(span: "14"), params: { credential: passkey_proof },
                                      headers: { "Accept-Encoding" => "gzip" }

    assert_response :success
    assert response.body.b.start_with?("PK"), "a zip, not a gzip stream"
    assert_not_equal "gzip", response.headers["Content-Encoding"]
    assert_match(/attachment; filename=.*diaberry-14days-#{Current.today.iso8601}\.zip/,
                 response.headers["Content-Disposition"])
    assert_includes response.headers["Cache-Control"].split(/,\s*/), "no-store"
    assert_includes response.headers["Cache-Control"].split(/,\s*/), "no-transform"
    assert_equal "no", response.headers["X-Accel-Buffering"]
    assert_equal %w[ README.txt readings.csv treatments.csv insulin.csv carbs.csv ],
                 zip_entries(response.body).keys
  end

  test "the CSV follows the unit the user reads" do
    @user.update!(units: "mgdl")

    assert_match(/,120,mg\/dL,Etc\/UTC,\d{4}-\d\d-\d\dT00:00:00Z\z/,
                 csv_export("readings.csv", span: "14").lines.second.strip)
  end

  test "the CSV is chronological even though the backfill imported newest-first" do
    # The backfill walks backwards, so ids descend as time ascends — an
    # id-ordered export would come out jumbled.
    seed_a_day(Current.today - 3, value: 130)
    seed_a_day(Current.today - 5, value: 140)

    lines = csv_export("readings.csv", span: "14").lines

    dates_and_times = lines.drop(1).map { it.split(",").first(2).join(" ") }
    assert_equal dates_and_times.sort, dates_and_times
  end

  test "the span decides how far back the export reaches" do
    seed_a_day(Current.today - 200, value: 200)

    assert_equal 49, csv_export("readings.csv", span: "14").lines.length

    assert_equal 97, csv_export("readings.csv", span: "all").lines.length
    assert_match(/diaberry-everything/, response.headers["Content-Disposition"])
  end

  test "the .berry carries the basal profile whole, and not the ring buffer" do
    BasalProfile.create!(starts_at: 2.days.ago, source_uid: "p1",
                         schedule: [ { "minutes" => 0, "rate" => 0.6 } ],
                         document: { "store" => { "default" => { "sens" => [ { "value" => 45 } ] } } })
    DeviceStatusDocument.create!(recorded_at: 1.minute.ago, source_uid: "ds-1",
                                 document: { "openaps" => { "iob" => { "iob" => 1.0 } } })

    lines = berry_export

    profile = berry_records("basal_profile", lines).sole
    assert_equal [ { "minutes" => 0, "rate" => 0.6 } ], profile["schedule"]
    assert_equal 45, profile.dig("document", "store", "default", "sens", 0, "value")
    assert_not_includes lines.map { it["t"] }, "device_status_document",
                        "a two-hour cache is not part of anybody's record"
    assert_not_includes lines.last["counts"].keys, "device_status_document"
  end

  test "the .berry carries no shares: they are credentials, not the record" do
    Share.mint!(name: "Mum", kind: "person")

    text = berry_text(berry_download)

    assert_not_includes text, "shares"
    assert_no_match(/Mum/, text)
  end

  test "the .berry carries what a person wrote, as text, and none of the keys" do
    @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                        api_secret: "hunter2secret", status: "ok")
    DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: Current.today - 1)
    Question.create!(text: "Ask about mornings")
    Appointment.create!(visited_on: Current.today, period_label: "Last 2 weeks",
                        stats_snapshot: [ { "label" => "Time in range", "value" => "100%" } ],
                        questions_text: "Ask about mornings", agreed_text: "Noted.")
    Report.create!(title: "Clinic visit summary", preset: "clinic",
                   sections: Report::PRESETS["clinic"], period_start: Current.today - 13,
                   period_end: Current.today, questions_snapshot: "[]")
    OnBoardSample.import([
      { sampled_at: Current.today.in_time_zone.change(hour: 3), day: Current.today,
        iob: -0.412, basal_iob: -0.688, bolus_iob: 0.276, cob: 0.0,
        device: "Trio", source_uid: "ds-1" }
    ])

    body = berry_download

    assert_equal "application/octet-stream", response.media_type
    text = berry_text(body)
    lines = berry_lines(body)

    assert_equal "Mia Molvik", berry_records("profile", lines).sole["name"]
    readings = berry_records("reading", lines)
    assert_equal 48, readings.length
    assert_equal 120, readings.first["value_mgdl"], "mg/dL, whatever unit the person reads in"
    assert_equal 1, berry_records("treatment", lines).length
    # What the loop said was on board leaves with the rest, negatives and all.
    on_board = berry_records("on_board_sample", lines).sole
    assert_in_delta(-0.412, on_board["iob"], 0.0001)
    assert_in_delta(-0.688, on_board["basal_iob"], 0.0001)
    assert_equal "Trio", on_board["device"]
    sick = berry_records("tag", lines).find { it["name"] == "Sick" }
    assert_equal [ (Current.today - 1).iso8601 ], berry_records("day_tag", lines).select { it["tag_id"] == sick["id"] }.map { it["day"] }
    assert_equal [ "Ask about mornings" ], berry_records("question", lines).map { it["text"] }
    assert_equal "Noted.", berry_records("appointment", lines).sole["agreed_text"]
    assert_equal "Clinic visit summary", berry_records("report", lines).sole["title"]
    assert_equal "[]", berry_records("report", lines).sole["questions_snapshot"]

    # the things that are not yours to carry elsewhere
    assert_no_match(/hunter2secret|mia-cgm\.example\.com/, text)
    assert_equal [], lines.map { it["t"] } & %w[ passkey device share reveal_link upload_credential nightscout_connection ]
    assert_no_match(/"day":"\d{4}-\d\d-\d\d"[^}]*"source_uid"|"source_uid"[^}]*"day":/, text,
                    "a reading is filed again on arrival; its day is never in the file")
  end

  test "a .berry with nothing in it is still a whole file" do
    GlucoseReading.delete_all
    Treatment.delete_all

    lines = berry_export

    assert_equal "berry", lines.first["t"]
    assert_equal "end", lines.last["t"]
    assert_equal 0, lines.last["counts"]["reading"]
    assert_equal 0, lines.last["counts"]["on_board_sample"]

    assert_equal "date,time,glucose,unit,timezone,utc\n", csv_export("readings.csv", span: "all")
    zip_entries(response.body).except("README.txt", "readings.csv").each do |name, text|
      assert_equal 1, text.lines.length, "#{name} is just its header"
    end
  end

  # ---- danger zone -----------------------------------------------------

  test "deleting the account needs the word typed" do
    assert_no_difference "User.count" do
      delete account_path, params: { confirm: "delete", credential: passkey_proof }
    end

    assert_redirected_to profile_path(anchor: "danger")
    assert_match(/Type DELETE/, flash[:danger_error])
    assert_nil flash[:alert], "said in the dialog, not the banner at the top"
  end

  # The M10 acceptance criterion.
  test "deleting the account leaves an empty database" do
    @user.create_nightscout_connection!(url: "https://a.example.com", api_secret: "s")
    DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: Current.today - 1)
    Question.create!(text: "Something")
    Appointment.create!(visited_on: Current.today, period_label: "Last 2 weeks")
    Report.create!(title: "R", preset: "clinic", sections: Report::PRESETS["clinic"],
                   period_start: Current.today - 13, period_end: Current.today)
    BasalProfile.create!(starts_at: 1.day.ago, source_uid: "p", schedule: [])
    DeviceStatusDocument.create!(recorded_at: 1.minute.ago, source_uid: "ds",
                                 document: { "device" => "Trio" })
    OnBoardSample.import([ { sampled_at: 1.hour.ago, day: Current.today,
                             iob: -0.4, source_uid: "ds-1" } ])

    delete account_path, params: { confirm: "DELETE", credential: passkey_proof }

    assert_redirected_to onboarding_path
    [ User, Passkey, NightscoutConnection, GlucoseReading, Treatment, OnBoardSample,
      DeviceStatusDocument, BasalProfile, DayStat, Tag, DayTag, Question, Appointment,
      Report ].each do |model|
      assert_equal 0, model.count, "#{model.name} should be empty"
    end
    assert_equal 0, ActiveStorage::Blob.count
  end

  # The avatar is a link to the profile on every page, and on the profile itself a
  # link to the page it is on. Pressed there, Turbo visited it as a new page, which
  # threw the scroll to the top and played the entrance twice; `replace` makes it a
  # refresh of the same address that morphs in place.
  test "the avatar refreshes the profile in place, and visits it from everywhere else" do
    get profile_path
    assert_select "a.avatar-button[href='/profile'][data-turbo-action=replace]", 1

    get root_path
    assert_select "a.avatar-button[href='/profile']", 1
    assert_select "a.avatar-button[data-turbo-action]", 0
  end

  # The dialog lists nothing: a paragraph of what goes was too long to read at
  # the moment of leaving. The line under the heading and the word to type are
  # all it says (SPEC §8.8 item 9); what the erase takes is SPEC §6.5's.
  test "the danger zone is one short line and the word to type, with no list of what goes" do
    get profile_path

    words = css_select("#danger").text.squish
    assert_includes words, "This removes your account and everything in it. It cannot be undone."
    assert_includes words, "Type DELETE to confirm, then your device will ask."
    [ "readings and treatments", "Therapy sheet", "patterns you ignored", "time zones",
      "backups this server made", "for good", "yours to delete", "backup copies kept on this server" ].each do |phrase|
      assert_not_includes words, phrase
    end
    assert_no_match(/[—–]/, words, "no dashes in copy")
  end

  # The one screen where someone is leaving is where they are offered everything
  # first (SPEC §8.8 item 9). It is a form of its own, above the word, because
  # HTML has no form within a form.
  test "the delete dialog offers a full backup first, above the word to type" do
    get profile_path

    assert_select "#danger dialog form[action=?]", berry_export_path(from: "danger"), count: 1
    assert_select "#danger dialog button", text: /Download a full backup/
    assert_select "#danger dialog form form", count: 0
    assert_select "#danger dialog form[action=?] input[name=confirm]", account_path, count: 1

    html = css_select("#danger dialog").to_s
    offer = html.index("Want a backup of your Diaberry data (just in case)?")
    assert_not_nil offer
    assert_operator offer, :<, html.index("Type DELETE to confirm")
    assert_operator offer, :>, html.index("Delete everything?")
    words = css_select("#danger").text.squish
    assert_no_match(/\bberry\b|[—–]/i, words, "no jargon, no dashes in copy")
  end

  test "deleting the account says everything is gone when it is" do
    delete account_path, params: { confirm: "DELETE", credential: passkey_proof }
    follow_redirect!

    assert_select ".notice", text: "Everything is gone. Diaberry is empty again."
    assert_select ".notice--alert", count: 0
  end

  # A backups directory that is a link is not entered (SPEC §13.3), so what is
  # in it is left, and the notice must not claim otherwise.
  test "deleting the account names a copy it could not remove instead of claiming everything is gone" do
    Dir.mktmpdir("diaberry-notice") do |root|
      real = Pathname(root).join("real").tap(&:mkpath)
      linked = Pathname(root).join("backups")
      linked.make_symlink(real)
      real.join("diaberry-2026-09-01.tar.age").write("x")

      with_copies_in(snapshots: Pathname(root).join("none"), backups: linked) do
        delete account_path, params: { confirm: "DELETE", credential: passkey_proof }
      end
      follow_redirect!

      assert_equal 0, User.count, "the account is gone whatever happened to the copies"
      assert_select ".notice--alert", text: "Your data is gone, but 1 copy on this server could not be removed " \
                                            "(backups/), so it is yours to delete."
      assert_select ".notice:not(.notice--alert)", count: 0
      assert real.join("diaberry-2026-09-01.tar.age").exist?
    end
  end

  test "the notice names three copies at most, and counts the rest" do
    skip "root can delete anything, so nothing here would stay" if Process.uid.zero?

    Dir.mktmpdir("diaberry-notice") do |root|
      backups = Pathname(root).join("backups").tap(&:mkpath)
      %w[01 02 03 04 05].each { backups.join("diaberry-2026-09-#{it}.tar.age").write("x") }
      backups.chmod(0o555)

      with_copies_in(snapshots: Pathname(root).join("none"), backups: backups) do
        delete account_path, params: { confirm: "DELETE", credential: passkey_proof }
      end
      follow_redirect!

      assert_select ".notice--alert", text: /5 copies on this server could not be removed \(backups\/diaberry-2026-09-01\.tar\.age, .*02.*, .*03.*and 2 more\), so they are yours to delete\./
    ensure
      backups.chmod(0o755)
    end
  end

  test "after deleting, the app is back to onboarding" do
    delete account_path, params: { confirm: "DELETE", credential: passkey_proof }

    get diary_path
    assert_redirected_to onboarding_path
  end

  test "the profile needs a session" do
    delete session_path

    get profile_path
    assert_redirected_to new_session_path

    patch profile_path, params: { user: { name: "Hacker" } }
    assert_redirected_to new_session_path
  end
  test "the profile arrives the same way the other screens do" do
    get profile_path

    assert_select ".view-rise"
  end
  # "Not sure" is a real answer: the chip says the type and stops there.
end
