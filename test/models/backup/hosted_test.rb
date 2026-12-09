require "test_helper"

class Backup::HostedTest < ActiveSupport::TestCase
  test "it is the Railway check, and no other host's" do
    with_env("RAILWAY_PROJECT_ID" => "0f3a") { assert_predicate Backup::Hosted, :on? }
    with_env("RAILWAY_PROJECT_ID" => nil) { assert_not Backup::Hosted.on? }
  end
end
