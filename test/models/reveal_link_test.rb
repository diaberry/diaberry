require "test_helper"

# The reveal / bind / fifteen-minute rule, which is the whole of this model
# (SPEC §3.16).
class RevealLinkTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to NOW
  end

  teardown { travel_back }

  test "an unrevealed link runs out at seven days" do
    link, token = RevealLink.mint!(kind: "share_setup")

    assert_not link.expired?
    assert_equal :intro, link.page_state("any-browser")
    assert_equal link, RevealLink.find_by_token(token)

    travel 8.days

    assert_predicate link.reload, :expired?
    assert_equal :ran_out, link.page_state("any-browser")
  end

  test "loading the page does not spend the link" do
    link, = RevealLink.mint!(kind: "invite")

    # A preview fetch by WhatsApp or Slack looks exactly like this.
    3.times { assert_equal :intro, link.page_state("preview-bot") }

    assert_not link.revealed?
  end

  test "reveal binds to the browser key" do
    link, = RevealLink.mint!(kind: "invite")

    link.reveal!("her-phone")

    assert_predicate link, :revealed?
    assert link.bound_to?("her-phone")
    assert_not link.bound_to?("someone-else")
    assert_not link.bound_to?(nil)
  end

  test "the same browser reads ready for fifteen minutes, then ran_out" do
    link, = RevealLink.mint!(kind: "invite")
    link.reveal!("her-phone")

    assert_equal :ready, link.page_state("her-phone")

    travel 14.minutes
    assert_equal :ready, link.page_state("her-phone"),
                 "she went to the App Store and came back"

    travel 2.minutes
    assert_equal :ran_out, link.page_state("her-phone")
  end

  test "another browser reads used within the grace" do
    link, = RevealLink.mint!(kind: "invite")
    link.reveal!("her-phone")

    assert_equal :used, link.page_state("his-laptop")
    assert_equal :used, link.page_state(nil), "and so does a browser carrying no cookie"
  end

  test "an upload_setup link holds the password encrypted and yields it" do
    link, token = RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p", app_label: "Trio")

    assert_equal "kq7f-8w2d-3m2p", link.password
    assert_equal UploadCredential.address, link.address
    assert_equal "Trio", link.app_label
    assert_equal "#{Diaberry.origin}/s/#{token}", link.url(token)

    raw = RevealLink.connection.select_value("SELECT secret FROM reveal_links WHERE id = #{link.id}")
    assert_no_match(/kq7f/, raw.to_s)
  end

  test "an invite yields its share's address and token" do
    share, share_token = Share.mint!(name: "Mum", kind: "person")

    assert_equal share.address, share.invite.address
    assert_equal share_token, share.invite.password
  end

  test "each kind lives at its own path" do
    { "invite" => "i", "share_setup" => "d", "upload_setup" => "s" }.each do |kind, letter|
      link, token = RevealLink.mint!(kind: kind)
      assert_equal "#{Diaberry.origin}/#{letter}/#{token}", link.url(token)
    end
  end

  test "a wrong token finds nothing" do
    RevealLink.mint!(kind: "invite")

    assert_nil RevealLink.find_by_token("wrongwrongwrong1")
    assert_nil RevealLink.find_by_token(nil)
  end

  test "removing a share takes its links with it" do
    share, = Share.mint!(name: "Mum", kind: "person")
    RevealLink.mint!(kind: "share_setup", share: share)

    assert_equal 2, RevealLink.count

    share.destroy

    assert_equal 0, RevealLink.count
  end
end
