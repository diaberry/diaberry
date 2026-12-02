require "test_helper"

# One row per person or device that can read your glucose (SPEC §3.15).
class ShareTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to NOW
  end

  teardown { travel_back }

  test "mint! makes a 16-character token and stores its digest" do
    share, token = Share.mint!(name: "Mum", kind: "person")

    assert_match(/\A[abcdefghijkmnpqrstuvwxyz23456789]{16}\z/, token)
    assert_equal Beacon::Secret.digest(token), share.token_digest
    assert_equal token, share.token, "kept so the invite page can print the address"

    raw = Share.connection.select_one("SELECT name, token FROM shares WHERE id = #{share.id}")
    assert_no_match(/Mum/, raw["name"])
    assert_no_match(/#{token}/, raw["token"])
  end

  test "authenticate finds by digest and refuses a wrong token" do
    share, token = Share.mint!(name: "Mum", kind: "person")
    share.update!(first_fetched_at: NOW, last_fetched_at: NOW)

    assert_equal share, Share.authenticate(token)
    assert_nil Share.authenticate("wrongwrongwrong1")
    assert_nil Share.authenticate(nil)
    assert_nil Share.authenticate("")
  end

  test "a person share starts waiting with an invite that expires in seven days" do
    share, = Share.mint!(name: "Mum", kind: "person")

    assert_equal :waiting, share.state
    assert_equal :todo, share.group
    assert_equal "Invite not opened yet · expires in 7 days", share.detail
    assert_equal "Send the invite again", share.action_label
    assert share.confirm_removal?
    assert_in_delta 7.days.from_now, share.invite.expires_at, 5
  end

  test "an opened invite inside its grace is waiting, says so, and offers a new one" do
    share, = Share.mint!(name: "Dad", kind: "person")
    share.invite.update!(revealed_at: NOW)

    travel 5.minutes

    assert_equal :waiting, share.reload.state
    assert_equal "Invite opened · not connected yet", share.detail
    assert_equal "Make a new invite", share.action_label, "the old link is bound to another browser"
    assert share.reinvite?
    assert share.confirm_removal?
  end

  test "an opened invite past its fifteen minutes is expired with the opened detail" do
    share, = Share.mint!(name: "Dad", kind: "person")
    share.invite.update!(revealed_at: NOW)

    travel 16.minutes

    assert_equal :expired, share.reload.state
    assert_equal "Opened, never connected · ran out 21 Aug 2026", share.detail
    assert_equal "Make a new invite", share.action_label
    assert_not share.confirm_removal?, "nothing still works, so the cross just removes it"
  end

  test "an unopened invite past seven days is expired" do
    share, = Share.mint!(name: "Dad", kind: "person")

    travel 8.days

    assert_equal :expired, share.reload.state
    assert_equal "Invite not opened yet · ran out 28 Aug 2026", share.detail
  end

  test "the first fetch makes it live with the since date" do
    share, = Share.mint!(name: "Mum", kind: "person")

    share.fetched!

    assert_equal :live, share.state
    assert_equal :live, share.group
    assert_equal "Since 21 Aug 2026", share.detail
    assert_nil share.action_label, "a working row offers nothing but the way out"
    assert share.confirm_removal?
  end

  test "thirty quiet days make it dormant and unservable" do
    share, token = Share.mint!(name: "Mum", kind: "person")
    share.fetched!

    travel 31.days

    assert_equal :dormant, share.reload.state
    assert_equal :dormant, share.group
    assert_equal "Nothing since 21 Aug 2026 · turned off", share.detail
    assert_not share.servable?
    assert_nil Share.authenticate(token), "an address left alive on a forgotten screen is the risk"
  end

  test "a device never fetched in seven days is expired and unservable" do
    share, token = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")

    assert_equal :waiting, share.state
    assert_equal "Not connected yet", share.detail
    assert_equal "See the address again", share.action_label
    assert_equal share, Share.authenticate(token)

    travel 8.days

    assert_equal :expired, share.reload.state
    assert_equal "Not connected · ran out 28 Aug 2026", share.detail
    assert_not share.servable?
    assert_nil Share.authenticate(token)
  end

  test "a device that did connect stays servable past seven days" do
    share, token = Share.mint!(name: "Watch", kind: "device", icon: "watch")
    share.fetched!

    travel 8.days

    assert_equal :live, share.reload.state
    assert_equal share, Share.authenticate(token)
  end

  test "Make a new invite resets the same row to waiting" do
    share, = Share.mint!(name: "Dad", kind: "person")
    first_invite = share.invite
    travel 8.days
    assert_equal :expired, share.reload.state

    share.reinvite!

    assert_equal :waiting, share.reload.state
    assert_not_equal first_invite.id, share.invite.id
    assert_equal 1, RevealLink.where(share: share).count, "one live invite per share"
  end

  test "the photo must be an image under 5 MB" do
    share, = Share.mint!(name: "Mum", kind: "person")

    share.photo.attach(io: StringIO.new("not an image"), filename: "x.txt", content_type: "text/plain")
    assert_not share.valid?
    assert_predicate share.errors[:photo], :any?

    share.photo.detach
    share.reload
    share.photo.attach(io: StringIO.new("\x89PNG\r\n"), filename: "m.png", content_type: "image/png")
    assert_predicate share, :valid?
  end

  # Not "image/anything": an SVG has no variant, and the page asks for one.
  test "an SVG is not a photo" do
    share, = Share.mint!(name: "Mum", kind: "person")

    share.photo.attach(io: StringIO.new("<svg xmlns='http://www.w3.org/2000/svg'/>"),
                       filename: "m.svg", content_type: "image/svg+xml")

    assert_not share.valid?
    assert_predicate share.errors[:photo], :any?
  end

  test "fetched! writes once a minute" do
    share, = Share.mint!(name: "Mum", kind: "person")

    share.fetched!
    first = share.reload.last_fetched_at

    share.fetched!
    assert_equal first, share.reload.last_fetched_at, "a follower polling every minute costs one write"

    travel 2.minutes
    share.fetched!
    assert_operator share.reload.last_fetched_at, :>, first
    assert_equal NOW, share.first_fetched_at, "the since date never moves"
  end

  test "the address is the whole credential" do
    share, token = Share.mint!(name: "Mum", kind: "person")

    assert_equal "#{Diaberry.origin}/b/#{token}", share.address
    assert_equal token, share.password
    assert_no_match(%r{https?://}, share.display_address)
    assert_match(%r{/b/#{token}\z}, share.display_address)
  end

  test "a kind and an icon outside the list are refused" do
    assert_raises(ActiveRecord::RecordInvalid) { Share.mint!(name: "x", kind: "robot") }
    assert_raises(ActiveRecord::RecordInvalid) { Share.mint!(name: "x", kind: "device", icon: "fridge") }
  end
end
