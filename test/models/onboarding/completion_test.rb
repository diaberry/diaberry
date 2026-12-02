require "test_helper"

# What the wizard's answers become (SPEC §8.1).
class Onboarding::CompletionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "Default with a Nightscout import creates a forgetful connection and a sized backfill" do
    credential, = UploadCredential.mint!(claimed: false)
    state = build(source_mode: "default", aid_app: "trio", ns_used: "yes", import_range: "3m",
                  upload_credential_id: credential.id,
                  nightscout_url: "https://a.example.com", nightscout_secret: "s",
                  nightscout_status: "ok")

    assert_enqueued_with job: BackfillJob, args: [ { target_days: 90 } ] do
      run!(state)
    end

    user = User.sole_user
    assert_predicate user, :default_mode?
    assert_equal "trio", user.aid_app
    assert_nil user.setup_finished_at, "the setup screen decides that, not this"
    assert_predicate user.nightscout_connection, :forget_after_import
    assert_not_predicate credential.reload, :pending?
  end

  test "a Sidecar account leaves no pending credential behind" do
    UploadCredential.mint!(claimed: false)
    state = build(source_mode: "sidecar", nightscout_url: "https://a.example.com",
                  nightscout_secret: "s", nightscout_status: "ok", import_range: "2w")

    run!(state)

    assert_predicate User.sole_user, :sidecar?
    assert_equal 0, UploadCredential.count
  end

  test "Everything I have asks for everything" do
    UploadCredential.mint!(claimed: false)
    state = build(source_mode: "default", aid_app: "trio", ns_used: "yes", import_range: "all",
                  nightscout_url: "https://a.example.com", nightscout_secret: "s")

    assert_enqueued_with job: BackfillJob,
                         args: [ { target_days: Nightscout::Backfill::EVERYTHING } ] do
      run!(state)
    end
  end

  test "Default without history claims the pending credential and enqueues nothing" do
    credential, = UploadCredential.mint!(claimed: false)
    state = build(source_mode: "default", aid_app: "trio", ns_used: "no",
                  upload_credential_id: credential.id)

    assert_no_enqueued_jobs only: BackfillJob do
      run!(state)
    end

    assert_nil User.sole_user.nightscout_connection
    assert_not_predicate credential.reload, :pending?
  end

  # The phone may already be uploading, so a Default account must never end up
  # without a credential (SPEC §3.13).
  test "Default mints a credential if the pending one vanished" do
    state = build(source_mode: "default", aid_app: "trio", ns_used: "no",
                  upload_credential_id: 999)

    run!(state)

    assert_equal 1, UploadCredential.count
    assert_not_predicate UploadCredential.sole, :pending?
  end

  test "Sidecar creates a reading connection and a fourteen-day backfill" do
    state = build(source_mode: "sidecar", nightscout_url: "https://a.example.com",
                  nightscout_secret: "s", nightscout_status: "ok")

    assert_enqueued_with job: BackfillJob, args: [ { target_days: 14 } ] do
      run!(state)
    end

    connection = User.sole_user.nightscout_connection
    assert_not connection.forget_after_import, "Sidecar keeps its source"
    assert_predicate connection, :reading?
    assert_equal 0, UploadCredential.count, "nothing uploads to us in Sidecar"
  end

  # Sidecar used to be fixed at fourteen days whatever was asked, and nothing
  # after onboarding reaches further back: the connect step's chip is the one
  # chance to bring the years across (SPEC §8.1 item 6).
  test "Sidecar's history chip sizes the backfill like Default's does" do
    state = build(source_mode: "sidecar", import_range: "3m", nightscout_url: "https://a.example.com",
                  nightscout_secret: "s", nightscout_status: "ok")

    assert_enqueued_with job: BackfillJob, args: [ { target_days: 90 } ] do
      run!(state)
    end

    connection = User.sole_user.nightscout_connection
    assert_not connection.forget_after_import, "a longer walk does not make the source temporary"
  end

  test "Sidecar's Everything I have asks for everything, and keeps the source" do
    state = build(source_mode: "sidecar", import_range: "all", nightscout_url: "https://a.example.com",
                  nightscout_secret: "s", nightscout_status: "ok")

    assert_enqueued_with job: BackfillJob,
                         args: [ { target_days: Nightscout::Backfill::EVERYTHING } ] do
      run!(state)
    end

    assert_not User.sole_user.nightscout_connection.forget_after_import
  end

  test "nothing is created when the passkey fails" do
    state = build(source_mode: "sidecar")

    result = Onboarding::Completion.new(state, credential: nil, challenge: nil).run

    assert_not result.ok?
    assert_equal 0, User.count
    assert_equal 0, Tag.count
  end

  private

  def build(**attributes)
    Onboarding::State.new({ name: "Mia Molvik", timezone: "UTC" }.merge(attributes).stringify_keys)
  end

  # The passkey ceremony is exercised end to end in the integration tests; here
  # it is stood in for so the paths either side of it can be read on their own.
  def run!(state)
    completion = Onboarding::Completion.new(state, credential: fake_credential,
                                            challenge: "challenge")
    def completion.create_passkey(user)
      user.passkeys.create!(external_id: SecureRandom.hex(8), public_key: "key",
                            sign_count: 0, nickname: "Test")
    end
    result = completion.run
    assert result.ok?, result.error
    result
  end

  def fake_credential
    Struct.new(:id, :public_key, :sign_count) do
      def verify(_challenge, **_options) = true
    end.new(SecureRandom.hex(8), "key", 0)
  end
end
