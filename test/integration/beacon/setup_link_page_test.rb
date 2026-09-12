require "test_helper"

# The pages that set up your own devices: `/s/` for the app that uploads,
# `/d/` for a screen that follows (SPEC §8.10).
class Beacon::SetupLinkPageTest < ActionDispatch::IntegrationTest
  # ---- /s/ : the app that uploads --------------------------------------

  test "/s/ names the app and reveals the upload address and password" do
    user = create_user(source_mode: "default", aid_app: "trio")
    Current.user = user
    UploadCredential.mint!(claimed: true)
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p",
                                    app_label: "Trio")

    get "/s/#{token}"

    assert_select "h1", text: "Connect Trio to Diaberry."
    assert_select ".invite__body", text: "You are on the phone that runs Trio. Diaberry will " \
      "give you an address and a password to paste into it, and then it runs by itself."
    assert_no_match(/kq7f/, response.body)

    post reveal_setup_link_path(prefix: "s", link_token: token)
    follow_redirect!

    assert_select "h1", text: "Two things and you're done."
    assert_select ".link-step__head", text: /Open Trio and find Nightscout/
    assert_select ".link-crumbs", text: "Trio → Settings → Services → Nightscout"
    assert_select ".link-field__value", text: UploadCredential.address.sub(%r{\Ahttps?://}, "")
    assert_select ".link-field__value", text: "kq7f-8w2d-3m2p"
  end

  test "/s/ works before any account exists" do
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p",
                                    app_label: "Loop")

    assert_predicate User, :none?

    get "/s/#{token}"

    assert_select "h1", text: "Connect Loop to Diaberry."

    post reveal_setup_link_path(prefix: "s", link_token: token)
    follow_redirect!

    assert_select ".link-crumbs", text: "Loop → Settings → Services → Add Service → Nightscout"
    assert_select ".link-field__value", text: "kq7f-8w2d-3m2p"
  end

  test "crumbs per app" do
    {
      "Trio" => "Trio → Settings → Services → Nightscout",
      "Loop" => "Loop → Settings → Services → Add Service → Nightscout",
      "Other AID System" => "Your app → Settings → Nightscout"
    }.each do |label, crumbs|
      RevealLink.delete_all
      _link, token = RevealLink.mint!(kind: "upload_setup", secret: "pw", app_label: label)

      post reveal_setup_link_path(prefix: "s", link_token: token)
      follow_redirect!

      assert_select ".link-crumbs", text: crumbs
      assert_select ".link-step .meta",
                    text: "If your app asks for anything beyond these two, leave it blank."
    end
  end

  # ---- /d/ : a screen that follows -------------------------------------

  test "/d/ reveals the share's address and password" do
    user = create_user(source_mode: "default")
    Current.user = user
    share, share_token = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
    _link, token = RevealLink.mint!(kind: "share_setup", share: share)

    get "/d/#{token}"

    assert_select "h1", text: "Connect Kitchen display to Diaberry."
    # The two words that keep the sentences true on a follower device.
    assert_select ".invite__body", text: "You are on the device that will follow you."

    post reveal_setup_link_path(prefix: "d", link_token: token)
    follow_redirect!

    assert_select ".link-step__head", text: /Open Kitchen display and find Nightscout/
    assert_select ".link-crumbs", text: "Your device → Settings → Nightscout"
    assert_select ".link-field__value", text: share.display_address
    assert_select ".link-field__value", text: share_token
  end

  # ---- the rule ---------------------------------------------------------

  test "a GET never spends it" do
    link, token = RevealLink.mint!(kind: "upload_setup", secret: "pw", app_label: "Trio")

    5.times { get "/s/#{token}" }

    assert_nil link.reload.revealed_at
    assert_no_match(/>pw</, response.body)
  end

  test "fifteen-minute grace on the same browser, used elsewhere, ran out after" do
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "pw", app_label: "Trio")
    post reveal_setup_link_path(prefix: "s", link_token: token)

    travel 14.minutes
    get "/s/#{token}"
    assert_select "h1", text: "Two things and you're done."

    other = open_session
    other.get "/s/#{token}"
    assert_includes other.response.body, "This page has already been opened."
    assert_no_match(/>pw</, other.response.body)

    travel 2.minutes
    get "/s/#{token}"
    assert_select "h1", text: "This page ran out."
    assert_no_match(/>pw</, response.body)
  end

  test "both closed states reassure" do
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "pw", app_label: "Trio")
    travel 8.days

    get "/s/#{token}"

    assert_select ".invite__reassure", text: "Nothing has gone wrong. These pages close " \
      "themselves so your password cannot sit in an old message forever."
  end

  test "a wrong token and a link of the other kind both read ran out" do
    get "/s/wrongwrongwrong1"
    assert_select "h1", text: "This page ran out."

    user = create_user(source_mode: "default")
    Current.user = user
    share, = Share.mint!(name: "Mum", kind: "person")

    # An invite is not a setup link, and must not be openable as one.
    get "/s/#{share.invite.token}"
    assert_select "h1", text: "This page ran out."
    assert_nil share.invite.reload.revealed_at
  end

  test "the token never reaches the log" do
    _link, token = RevealLink.mint!(kind: "upload_setup", secret: "pw", app_label: "Trio")
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)

    get "/d/#{token}"

    assert_no_match(/#{Regexp.escape(token)}/, captured.string)
    assert_match(/link_token=\[FILTERED\]/, captured.string)
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end
end
