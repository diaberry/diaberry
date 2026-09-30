require "test_helper"

# The account step with a backup staged (SPEC §8.1, §8.12.5).
class Onboarding::CompletionBackupTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "a staged file that has gone by the time the account is made says so, and makes nothing" do
    build_a_small_diary
    summary = Berry::Check.call(berry_source(written_berry_lines))
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "diaberry.berry",
                                                  content_type: "application/octet-stream")
    state = Onboarding::State.new.tap { it.stage_berry(blob, summary) }
    erase_everything
    ActiveStorage::Blob.where(id: blob.id).delete_all

    result = Onboarding::Completion.new(state, credential: Object.new, challenge: "challenge").run

    assert_not result.ok?
    assert_equal Onboarding::Completion::BACKUP_GONE, result.error
    assert_equal 0, User.count
    assert_no_enqueued_jobs only: [ BerryRestoreJob, BackfillJob ]
  end
end
