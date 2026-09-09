require "test_helper"

# The About line reads the updater's status file — the one bridge from the
# host-side updater into the app, written from outside, read locally
# (SPEC §13.4). Every shape it can hold gets a sentence, and a missing or
# garbled file gets the honest default, never an error.
class Updater::StatusTest < ActiveSupport::TestCase
  test "no file at all means updates are manual" do
    Dir.mktmpdir do |dir|
      status = Updater::Status.read(root: Pathname.new(dir))

      assert_equal "Manual Update Version", status.line
      assert_predicate status, :manual?
    end
  end

  test "a garbled file is tolerated silently" do
    with_status("this is not json {{{") do |status|
      assert_equal Updater::Status::MANUAL, status.line
      assert_predicate status, :manual?
    end
  end

  # `manual?` is what holds back the About line's "no update button, on
  # purpose": an install nothing updates gets the label and nothing after it.
  test "a status file from the updater is not manual" do
    with_status({ checked_at: "2026-08-23T04:12:00Z", result: "up_to_date" }.to_json) do |status|
      assert_not_predicate status, :manual?
    end
  end

  test "up to date, checked this morning" do
    travel_to Time.zone.local(2026, 8, 23, 15, 0) do
      with_status({ checked_at: "2026-08-23T04:12:00Z", running_version: "0.1.0",
                    result: "up_to_date", detail: "" }.to_json) do |status|
        assert_equal "It updates itself — last checked this morning, up to date.", status.line
      end
    end
  end

  test "updated from the previous version, last night" do
    travel_to Time.zone.local(2026, 8, 23, 15, 0) do
      with_status({ checked_at: "2026-08-22T04:12:00Z", running_version: "0.2.0",
                    result: "updated_from", detail: "0.1.0", updated_epoch: 1 }.to_json) do |status|
        assert_equal "Updated from 0.1.0 last night — quietly, as intended.", status.line
      end
    end
  end

  test "a failed update says it will retry and where the details are" do
    travel_to Time.zone.local(2026, 8, 23, 15, 0) do
      with_status({ checked_at: "2026-08-10T04:12:00Z", running_version: "0.1.0",
                    result: "update_failed", detail: "update to 0.2.0 failed; boom" }.to_json) do |status|
        assert_equal "An update failed on 10 August — it will retry tonight. " \
                     "Details: docker logs diaberry", status.line
      end
    end
  end

  private

  def with_status(content)
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      FileUtils.mkdir_p(root.join("updater"))
      File.write(root.join(Updater::Status::FILE), content)
      yield Updater::Status.read(root: root)
    end
  end
end
