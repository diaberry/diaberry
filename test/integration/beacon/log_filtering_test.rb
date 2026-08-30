require "test_helper"

# The point of the middleware, proved against the real log (SPEC §6.6).
#
# A share link is a working credential. If it reaches a log line, then anyone
# who can read the logs - a hosting provider's console, a shipped bug report,
# a screen share - can read that person's glucose for as long as the link
# lives.
class Beacon::LogFilteringTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user(timezone: "UTC", source_mode: "default")
    Current.user = @user
    @share, @token = Share.mint!(name: "Mum", kind: "person")

    @captured = StringIO.new
    @listener = ActiveSupport::Logger.new(@captured)
    Rails.logger.broadcast_to(@listener)
  end

  teardown { Rails.logger.stop_broadcasting_to(@listener) }

  test "a share token never reaches the log" do
    get "/b/#{@token}/api/v1/entries.json"

    assert_no_match(/#{Regexp.escape(@token)}/, log,
                    "the token is a password and this is a log file")
    assert_match(/share_token=\[FILTERED\]/, log)
    assert_match(%r{/b/_/api/v1/entries}, log)
  end

  test "an invite token never reaches the log" do
    _link, token = RevealLink.mint!(kind: "invite", share: @share)

    get "/i/#{token}"

    assert_no_match(/#{Regexp.escape(token)}/, log)
    assert_match(/link_token=\[FILTERED\]/, log)
  end

  test "an upload secret in a query string never reaches the log" do
    _credential, password = UploadCredential.mint!(claimed: true)

    get "/api/v1/status.json?secret=#{Digest::SHA1.hexdigest(password)}"

    assert_no_match(/#{Digest::SHA1.hexdigest(password)}/, log)
    assert_match(/secret=\[FILTERED\]/, log)
  end

  private

  def log = @captured.string
end
