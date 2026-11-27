require "test_helper"

# About reads two files under storage/updater and nothing else (SPEC §8.8
# item 7, §13.4): the host-side updater's status.json, which is the only thing
# that knows the channel and when it last looked, and the image's own
# installed.json, stamped the first time a version boots on a volume. Every
# shape gets its lines, and a missing or garbled file gets the honest default,
# never an error. The test environment is not production, so "Dev" is what no
# files mean here, and `production: true` is the same read inside an image.
class Updater::StatusTest < ActiveSupport::TestCase
  test "no files at all is a dev copy with no date" do
    Dir.mktmpdir do |dir|
      status = Updater::Status.read(root: Pathname.new(dir))

      assert_equal "Dev version", status.edition
      assert_nil status.updated_line
      assert_nil status.checked_line
      assert_nil status.failure_line
      assert_not_predicate status, :updater?
    end
  end

  # An image nothing has reported to (a container started by hand) is not a
  # developer's checkout: "Dev" there is false, and the default is Stable.
  test "no files at all in production is stable, still with no date and no check" do
    Dir.mktmpdir do |dir|
      status = Updater::Status.read(root: Pathname.new(dir), production: true)

      assert_equal "Stable version", status.edition
      assert_nil status.updated_line
      assert_nil status.checked_line
      assert_nil status.failure_line
      assert_not_predicate status, :updater?
    end
  end

  test "an installed marker alone in production gives a date and nothing to check" do
    with_files(installed: { version: "3.0.4", at: "2026-11-20T14:27:00Z" }.to_json, production: true) do |status|
      Current.user = create_user(timezone: "UTC", clock: "12h")
      assert_equal "Stable version", status.edition
      assert_equal "Updated 20 November 2026, 2:27 pm", status.updated_line
      assert_nil status.checked_line
    end
  ensure
    Current.reset
  end

  test "a garbled status file is tolerated silently, as a dev copy" do
    with_files(status: "this is not json {{{") do |status|
      assert_equal Updater::Status::DEV, status.edition
      assert_nil status.checked_line
      assert_nil status.failure_line
    end
  end

  test "a garbled status file in production is stable, and says nothing more" do
    with_files(status: "this is not json {{{", production: true) do |status|
      assert_equal "Stable version", status.edition
      assert_nil status.checked_line
      assert_nil status.failure_line
    end
  end

  # What the updater says wins over where the copy runs.
  test "the updater's channel names the edition in production too" do
    with_files(status: { checked_at: "2026-08-23T04:12:00Z", channel: "edge", result: "up_to_date" }.to_json,
               production: true) do |status|
      assert_equal "Edge version", status.edition
    end
  end

  test "the updater's channel names the edition" do
    with_files(status: { checked_at: "2026-08-23T04:12:00Z", channel: "edge", result: "up_to_date" }.to_json) do |status|
      assert_equal "Edge version", status.edition
      assert_predicate status, :updater?
    end
    with_files(status: { checked_at: "2026-08-23T04:12:00Z", channel: "stable", result: "up_to_date" }.to_json) do |status|
      assert_equal "Stable version", status.edition
    end
  end

  # No channel is the installer's one default, not a finding about what the
  # machine follows.
  test "a status file without a channel is stable" do
    with_files(status: { checked_at: "2026-08-23T04:12:00Z", running_version: "0.2.0",
                         result: "updated_from", detail: "0.1.0", updated_epoch: 1 }.to_json) do |status|
      assert_equal "Stable version", status.edition
    end
  end

  # An unknown channel — a future updater's — still gets a label, not a blank.
  test "an unknown channel falls back to stable" do
    with_files(status: { checked_at: "2026-08-23T04:12:00Z", channel: "nightly", result: "up_to_date" }.to_json) do |status|
      assert_equal "Stable version", status.edition
    end
  end

  test "the installed marker gives the date, in the user's own clock" do
    with_files(installed: { version: "2.0.1", at: "2026-01-01T12:20:00Z" }.to_json) do |status|
      # The 24-hour clock this was written for (SPEC §4.9).
      Current.user = create_user(timezone: "UTC", clock: "24h")
      assert_equal "Updated 1 January 2026, 12:20", status.updated_line

      Current.user.update!(timezone: "Europe/Oslo")
      assert_equal "Updated 1 January 2026, 13:20", status.updated_line

      Current.user.update!(clock: "12h")
      assert_equal "Updated 1 January 2026, 1:20 pm", status.updated_line

      Current.user = nil
      assert_equal "Updated 1 January 2026, 12:20 pm", status.updated_line,
                   "with no account there is no clock to follow, and 12-hour is the default"
    end
  ensure
    Current.reset
  end

  test "an installed marker without a time gives no date" do
    with_files(installed: { version: "2.0.1" }.to_json) do |status|
      assert_nil status.updated_line
    end
  end

  # A quiet update has nothing to add to the lines above; a failed one does.
  test "only a failed update adds a failure sentence" do
    travel_to Time.utc(2026, 8, 23, 15, 0) do
      with_files(status: { checked_at: "2026-08-23T04:12:00Z", channel: "stable",
                           result: "updated_from", detail: "0.1.0", updated_epoch: 1 }.to_json) do |status|
        assert_nil status.failure_line
      end
      with_files(status: { checked_at: "2026-08-10T04:12:00Z", channel: "stable", running_version: "0.1.0",
                           result: "update_failed", detail: "update to 0.2.0 failed; boom" }.to_json) do |status|
        assert_equal "The update on 10 August didn't go through. You're still on #{Diaberry::VERSION} " \
                     "and your data is safe. It tries again tonight. Details: docker logs diaberry",
                     status.failure_line
      end
    end
  end

  # The subject says when, in the same words the Checked line uses, from the
  # same decision about the user's own calendar.
  test "the failure sentence names the update by when it was" do
    tail = "didn't go through. You're still on #{Diaberry::VERSION} and your data is safe. " \
           "It tries again tonight. Details: docker logs diaberry"
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      {
        "2026-11-27T04:12:00Z" => "This morning's update",
        "2026-11-27T11:59:59Z" => "This morning's update",
        "2026-11-27T12:00:00Z" => "Today's update",
        "2026-11-27T13:00:00Z" => "Today's update",
        "2026-11-26T04:12:00Z" => "Last night's update",
        "2026-11-25T04:12:00Z" => "The update on 25 November",
        "2026-08-12T04:12:00Z" => "The update on 12 August"
      }.each do |checked_at, subject|
        with_files(status: failed(checked_at)) do |status|
          assert_equal "#{subject} #{tail}", status.failure_line, "checked at #{checked_at}"
        end
      end
    end
  end

  test "a failure with no readable time is the latest update" do
    tail = "didn't go through. You're still on #{Diaberry::VERSION} and your data is safe. " \
           "It tries again tonight. Details: docker logs diaberry"
    [ { result: "update_failed", channel: "stable" },
      { result: "update_failed", channel: "stable", checked_at: "some night" },
      { result: "update_failed", channel: "stable", checked_at: nil } ].each do |raw|
      with_files(status: raw.to_json) do |status|
        assert_equal "The latest update #{tail}", status.failure_line, raw.inspect
      end
    end
  end

  test "a failed run has no Checked line, because its own sentence says when" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      with_files(status: failed("2026-11-27T04:12:00Z")) do |status|
        assert_nil status.checked_line
        assert_predicate status.failure_line, :present?
      end
    end
  end

  test "nothing is said of a failure the updater did not report" do
    with_files(status: { checked_at: "2026-11-27T04:12:00Z", channel: "stable", result: "up_to_date" }.to_json) do |status|
      assert_nil status.failure_line
    end
  end

  # The phrase after "Checked", for the combined backup line ("Backup made last
  # night (updates checked last night)"). Only a check that is recent and did not
  # fail has one: a stale check and a failed run have lines of their own.
  test "checked_words is what follows Checked, when the check is fresh" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      {
        "2026-11-27T04:12:00Z" => "this morning",
        "2026-11-27T13:00:00Z" => "today",
        "2026-11-26T04:12:00Z" => "last night",
        "2026-11-25T04:12:00Z" => "on 25 November",
        "2026-11-24T15:00:00Z" => "on 24 November"
      }.each do |checked_at, words|
        with_files(status: checked(checked_at)) do |status|
          assert_equal words, status.checked_words, checked_at
          assert_equal "Checked #{words}", status.checked_line, "the same decision as the line"
        end
      end
    end
  end

  test "checked_words is nil for a stale check, a failed run and a copy nothing reports to" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      with_files(status: checked("2026-11-24T14:59:59Z")) do |status|
        assert_nil status.checked_words
        assert_equal "Last checked on 24 November", status.checked_line, "the line is unchanged"
      end
      with_files(status: failed("2026-11-27T04:12:00Z")) do |status|
        assert_nil status.checked_words
        assert_predicate status.failure_line, :present?
      end
      with_files(status: { result: "up_to_date", channel: "stable" }.to_json) do |status|
        assert_nil status.checked_words, "no readable time"
      end
      with_files(status: { checked_at: "2026-11-27T04:12:00Z", result: "from the future" }.to_json) do |status|
        assert_nil status.checked_words, "an unknown result is no updater"
      end
      with_files do |status|
        assert_nil status.checked_words
      end
    end
  end

  # The third line is the updater's own checked_at, in the same voice as the
  # failure sentence: this morning, today, last night, on a date.
  test "the check is named by when it was" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      {
        "2026-11-27T04:12:00Z" => "Checked this morning",
        "2026-11-27T11:59:59Z" => "Checked this morning",
        "2026-11-27T12:00:00Z" => "Checked today",
        "2026-11-27T14:59:00Z" => "Checked today",
        "2026-11-26T04:12:00Z" => "Checked last night",
        "2026-11-26T23:30:00Z" => "Checked last night",
        "2026-11-25T04:12:00Z" => "Checked on 25 November"
      }.each do |checked_at, line|
        with_files(status: checked(checked_at)) do |status|
          assert_equal line, status.checked_line, "checked at #{checked_at}"
        end
      end
    end
  end

  # The nightly run writes checked_at every night, so a quiet month is normal
  # and says so; only a run that stopped turns the line into a fact with a date.
  test "a check older than the stale limit says when, as a fact" do
    assert_equal 3.days, Updater::Status::STALE_AFTER

    travel_to Time.utc(2026, 11, 27, 15, 0) do
      # Exactly three days is not past it, one second more is.
      with_files(status: checked("2026-11-24T15:00:00Z")) do |status|
        assert_equal "Checked on 24 November", status.checked_line
      end
      with_files(status: checked("2026-11-24T14:59:59Z")) do |status|
        assert_equal "Last checked on 24 November", status.checked_line
      end
      with_files(status: checked("2026-11-20T04:12:00Z")) do |status|
        assert_equal "Last checked on 20 November", status.checked_line
      end
    end
  end

  # The third line is a fact about the updater, and a copy it never wrote for
  # has nothing to say. A quiet month with no release still has a Checked line
  # if the timer ran.
  test "a month without a release still reads as checked" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      with_files(status: checked("2026-11-27T04:12:00Z"),
                 installed: { version: "3.0.4", at: "2026-10-25T09:00:00Z" }.to_json) do |status|
        assert_equal "Updated 25 October 2026, 9:00 am", status.updated_line
        assert_equal "Checked this morning", status.checked_line
      end
    end
  end

  test "a check whose time is missing or unreadable gives no line" do
    [ { result: "up_to_date", channel: "stable" },
      { result: "up_to_date", channel: "stable", checked_at: "some night" },
      { result: "up_to_date", channel: "stable", checked_at: nil } ].each do |raw|
      with_files(status: raw.to_json) do |status|
        assert_nil status.checked_line, raw.inspect
      end
    end
  end

  test "an unknown result is no updater, so no Checked line and no failure either" do
    with_files(status: { checked_at: "2026-11-27T04:12:00Z", channel: "edge", result: "from the future" }.to_json) do |status|
      assert_not_predicate status, :updater?
      assert_equal Updater::Status::DEV, status.edition
      assert_nil status.checked_line
      assert_nil status.failure_line
    end
  end

  # A clock that ran ahead of ours is not a reason to look neglected.
  test "a check in the future is not stale" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      with_files(status: checked("2026-11-27T17:00:00Z")) do |status|
        assert_equal "Checked today", status.checked_line
      end
      with_files(status: checked("2026-11-30T04:00:00Z")) do |status|
        assert_not status.checked_line.start_with?("Last checked"), status.checked_line
        assert status.checked_line.start_with?("Checked "), status.checked_line
      end
    end
  end

  test "the lines follow the user's own day, not the server's" do
    # 23:30 UTC on the 26th is 00:30 on the 27th in Oslo: this morning, there.
    travel_to Time.utc(2026, 11, 27, 9, 0) do
      with_files(status: checked("2026-11-26T23:30:00Z")) do |status|
        Current.user = create_user(timezone: "UTC")
        assert_equal "Checked last night", status.checked_line

        Current.user.update!(timezone: "Europe/Oslo")
        assert_equal "Checked this morning", status.checked_line
      end
    end
  ensure
    Current.reset
  end

  # Decided: nothing About says carries a dash, the failure sentence above all.
  # Asserted over every line it can print, in every state it can be in.
  test "no line About prints has a dash in it" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      lines = []
      [ failed("2026-11-27T04:12:00Z"), failed("2026-11-27T13:00:00Z"), failed("2026-11-26T04:12:00Z"),
        failed("2026-08-12T04:12:00Z"), { result: "update_failed" }.to_json,
        checked("2026-11-27T04:12:00Z"), checked("2026-11-26T04:12:00Z"), checked("2026-11-25T04:12:00Z"),
        checked("2026-11-10T04:12:00Z") ].each do |raw|
        with_files(status: raw, installed: { version: "3.0.4", at: "2026-11-20T14:27:00Z" }.to_json) do |status|
          lines.push(status.failure_line, status.checked_line, status.updated_line, status.edition)
        end
      end

      lines.compact!
      assert_operator lines.size, :>=, 20
      lines.each do |line|
        assert_not_includes line, "—"
        assert_not_includes line, "–"
      end
    end
  end

  test "the failure sentence has no em dash" do
    with_files(status: failed("2026-08-12T04:12:00Z")) do |status|
      assert_not_includes status.failure_line, "—"
    end
  end

  private

  def with_files(status: nil, installed: nil, production: false)
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      FileUtils.mkdir_p(root.join("updater"))
      File.write(root.join(Updater::Status::FILE), status) if status
      File.write(root.join(Updater::Status::INSTALLED_FILE), installed) if installed
      yield Updater::Status.read(root: root, production: production)
    end
  end

  def checked(at, result: "up_to_date")
    { checked_at: at, running_version: Diaberry::VERSION, channel: "stable", result: result, detail: "" }.to_json
  end

  def failed(at) = checked(at, result: "update_failed")
end
