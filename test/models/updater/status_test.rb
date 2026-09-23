require "test_helper"

# About reads two files under storage/updater and nothing else (SPEC §8.8
# item 7, §13.4): the host-side updater's status.json, which is the only thing
# that knows the channel, and the image's own installed.json, stamped the first
# time a version boots on a volume. Every shape gets its two lines, and a
# missing or garbled file gets the honest default, never an error.
class Updater::StatusTest < ActiveSupport::TestCase
  test "no files at all is a dev copy with no date" do
    Dir.mktmpdir do |dir|
      status = Updater::Status.read(root: Pathname.new(dir))

      assert_equal "Dev version", status.edition
      assert_nil status.updated_line
      assert_nil status.failure_line
      assert_not_predicate status, :updater?
    end
  end

  test "a garbled status file is tolerated silently, as a dev copy" do
    with_files(status: "this is not json {{{") do |status|
      assert_equal Updater::Status::DEV, status.edition
      assert_nil status.failure_line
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

  # An updater copied to the host before the channel field existed writes
  # none, and it only ever followed stable — the installer's one default.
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
      assert_equal "Last updated on 1 January 2026, 12:20", status.updated_line

      Current.user.update!(timezone: "Europe/Oslo")
      assert_equal "Last updated on 1 January 2026, 13:20", status.updated_line

      Current.user.update!(clock: "12h")
      assert_equal "Last updated on 1 January 2026, 1:20 pm", status.updated_line

      Current.user = nil
      assert_equal "Last updated on 1 January 2026, 12:20 pm", status.updated_line,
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

  # A quiet update has nothing to add to the two lines; a failed one does.
  test "only a failed update adds a third line" do
    travel_to Time.zone.local(2026, 8, 23, 15, 0) do
      with_files(status: { checked_at: "2026-08-23T04:12:00Z", channel: "stable",
                           result: "updated_from", detail: "0.1.0", updated_epoch: 1 }.to_json) do |status|
        assert_nil status.failure_line
      end
      with_files(status: { checked_at: "2026-08-10T04:12:00Z", channel: "stable", running_version: "0.1.0",
                           result: "update_failed", detail: "update to 0.2.0 failed; boom" }.to_json) do |status|
        assert_equal "An update failed on 10 August — it will retry tonight. " \
                     "Details: docker logs diaberry", status.failure_line
      end
    end
  end

  private

  def with_files(status: nil, installed: nil)
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      FileUtils.mkdir_p(root.join("updater"))
      File.write(root.join(Updater::Status::FILE), status) if status
      File.write(root.join(Updater::Status::INSTALLED_FILE), installed) if installed
      yield Updater::Status.read(root: root)
    end
  end
end
