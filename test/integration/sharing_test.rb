require "test_helper"

# Who's looking out for me (SPEC §8.9).
class SharingTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user_with_passkey(timezone: "UTC", source_mode: "default", aid_app: "trio")
    Current.user = @user
    UploadCredential.mint!(claimed: true)
    sign_in_with_passkey
    travel_to NOW
  end

  teardown { travel_back }

  test "the empty state has the two-line sentence and two buttons" do
    get profile_path

    assert_select ".section-rule span", text: "Who's looking out for me"
    assert_select ".sharing__empty",
                  text: "Nobody yet. Add someone who should be able to see your numbers."
    assert_select "a", text: "Add a person"
    assert_select "a", text: "Add a device"
    assert_select ".share-row", count: 0
  end

  # One list, and no headings over it: every row says where it stands, and
  # nobody has more than about three of these (SPEC §8.9).
  test "rows are one list, working connections first and what has stopped last" do
    live, = Share.mint!(name: "Mum", kind: "person")
    live.fetched!
    Share.mint!(name: "Dad", kind: "person")

    get profile_path

    assert_select ".group-label", 0
    assert_equal %w[Mum Dad], css_select(".share-row__name").map(&:text)

    dormant, = Share.mint!(name: "Old tablet", kind: "device", icon: "tablet")
    dormant.fetched!
    dormant.update!(first_fetched_at: 60.days.ago, last_fetched_at: 40.days.ago)

    get profile_path

    assert_select ".group-label", 0
    assert_equal %w[Mum Dad Old\ tablet], css_select(".share-row__name").map(&:text)
    assert_select ".share-row .dot--dormant", 1, "the stopped row still says so itself"
  end

  test "a live row has no action button and asks before turning off" do
    share, = Share.mint!(name: "Mum", kind: "person")
    share.fetched!

    get profile_path

    assert_select ".share-row .dot--live"
    assert_select ".share-row .meta", text: "Since 21 Aug 2026"
    assert_select ".share-row a.pill", count: 0, text: /invite|address/i
    assert_select ".share-row__confirm", text: /Turn this link off\?/
    assert_select ".share-row__confirm button", text: "Turn off"
    assert_select ".share-row button", text: "Cancel"
  end

  test "an expired row deletes on the first press with Remove name" do
    share, = Share.mint!(name: "Dad", kind: "person")
    share.invite.update!(revealed_at: NOW)
    travel 8.days

    get profile_path

    assert_select ".share-row .dot--expired"
    assert_select ".share-row .meta", text: "Opened, never connected · ran out 21 Aug 2026"
    assert_select ".share-row__confirm", count: 0
    assert_select "button[aria-label=?]", "Remove Dad"
    assert_select "form[action=?]", share_path(share)
  end

  test "a dormant row deletes on the first press" do
    share, = Share.mint!(name: "Old tablet", kind: "device", icon: "tablet")
    share.update!(first_fetched_at: 60.days.ago, last_fetched_at: 40.days.ago)

    get profile_path

    assert_select ".share-row .dot--dormant"
    assert_select ".share-row__confirm", count: 0
    assert_select "button[aria-label=?]", "Remove Old tablet"
  end

  test "a waiting person row offers the invite again and a waiting device the address" do
    person, = Share.mint!(name: "Mum", kind: "person")
    device, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")

    get profile_path

    assert_select "a[href=?]", profile_path(panel: person.id), text: "Send the invite again"
    assert_select "a[href=?]", profile_path(panel: device.id), text: "See the address again"
    assert_select ".share-row .dot--waiting", count: 2
  end

  # The pill is for a wider screen and the ⋯ menu for a phone; both are in the
  # page and the stylesheet shows one (SPEC §8.9). A row with nothing to offer
  # has neither, and keeps its ✕.
  test "a row's action is a pill and the one item of a menu, and a live row has neither" do
    person, = Share.mint!(name: "Mum", kind: "person")
    live, = Share.mint!(name: "Dad", kind: "person")
    live.fetched!

    get profile_path

    assert_select ".share-row__more", 1
    assert_select ".share-row__more button.more-button[aria-haspopup=menu][aria-label=?] svg", "More for Mum"
    assert_select ".share-row__more .menu__list[hidden][role=menu] a[role=menuitem][href=?]",
                  profile_path(panel: person.id), text: "Send the invite again"
    assert_select "a.pill.share-row__wide[href=?]", profile_path(panel: person.id), text: "Send the invite again"
    assert_select ".share-row .share-row__remove", 2, "every row keeps its cross"
  end

  test "an opened invite offers a new one instead of the panel with the spent link" do
    share, = Share.mint!(name: "Mum", kind: "person")
    share.invite.update!(revealed_at: NOW)

    get profile_path

    assert_select ".share-row .dot--waiting"
    assert_select ".share-row .meta", text: "Invite opened · not connected yet"
    assert_select "a[href=?]", profile_path(panel: share.id), count: 0
    assert_select "form[action=?] button", invite_share_path(share), text: "Make a new invite"
  end

  test "the composer for a person has Their name and the photo pill" do
    get profile_path(add: "person")

    assert_select "h3", text: "Add a person"
    assert_select "label", text: /Their name/
    assert_select "input[name='share[name]'][placeholder=Anna]"
    assert_select "label", text: "Add a photo"
    assert_select "input[type=file][name='share[photo]']"
    # The place a chosen photo shows before anything is saved (issue #5):
    # there until the controller fills it, and empty so it fetches nothing.
    assert_select "img.share-composer__picture[hidden]:not([src])", count: 1
    assert_select ".share-composer .meta", text: "Only you ever see this name and photo. " \
      "They are how you tell your links apart later."
    assert_select "input[type=submit][value=?]", "Make a link"
    assert_select "a", text: "Cancel"
  end

  test "the composer for a device has Call it and four icons" do
    get profile_path(add: "device")

    assert_select "h3", text: "Add a device"
    assert_select "label", text: /Call it/
    Share::ICONS.each { assert_select "input[type=radio][name='share[icon]'][value=?]", it }
    assert_select "input[type=radio][value=display][checked]"
    assert_select ".share-composer .meta", text: "Anything that takes a Nightscout address."
  end

  test "making a link redirects to the open panel" do
    post shares_path, params: { share: { name: "Mum", kind: "person" } }

    share = Share.sole
    assert_redirected_to profile_path(panel: share.id)
    assert_equal "Mum", share.name
    assert_predicate share, :person?
    assert share.invite.present?
  end

  test "a device link keeps its icon" do
    post shares_path, params: { share: { name: "Kitchen display", kind: "device", icon: "watch" } }

    assert_equal "watch", Share.sole.icon
    assert_nil Share.sole.invite
  end

  test "a nameless link is refused" do
    post shares_path, params: { share: { name: "  ", kind: "person" } }

    assert_equal 0, Share.count
  end

  test "Make a new invite resets the row to waiting with a fresh token" do
    share, = Share.mint!(name: "Dad", kind: "person")
    old_invite = share.invite
    travel 8.days
    assert_equal :expired, share.reload.state

    post invite_share_path(share)

    assert_redirected_to profile_path(panel: share.id)
    assert_equal :waiting, share.reload.state
    assert_not_equal old_invite.id, share.invite.id
  end

  # No notice: the row going is the answer, and the section answers inside its
  # own frame, which drops anything rendered outside it (§8.8.3's ruling).
  test "turning a link off takes the row and its invite with it" do
    share, = Share.mint!(name: "Mum", kind: "person")

    delete share_path(share)

    assert_redirected_to profile_path
    assert_nil flash[:notice]
    assert_equal 0, Share.count
    assert_equal 0, RevealLink.count
  end

  # The row's right side is one group, so the question can take its place:
  # the ✕ inside it is a toggle, not a second form (SPEC §8.9).
  test "a live row's action and cross are one group, with the question beside them" do
    share, = Share.mint!(name: "Mum", kind: "person")
    share.fetched!

    get profile_path

    assert_select ".share-row__actions[data-disclosure-target=swap]" do
      assert_select "button.share-row__remove.x-button[data-disclosure-target=toggle] svg"
    end
    assert_select ".share-row__confirm[data-disclosure-target=panel][hidden]", 1
    assert_select ".share-row__actions[hidden]", 0
  end

  # Nothing under the buttons about where this install can be reached from: the
  # app could not tell a tailnet from a laptop, and said "tailnet" on both
  # (SPEC §8.9). The manual is where reachability is explained.
  test "the sharing section says nothing about reachability" do
    get profile_path

    assert_select ".sharing .meta", 0
    assert_select ".sharing", text: /tailnet/, count: 0
  end

  test "a nameless link is refused beside the field, not at the top of the page" do
    post shares_path, params: { share: { kind: "person", name: " " } }

    assert_response :unprocessable_entity
    assert_nil flash[:alert]
    assert_select ".share-composer .field-error",
                  text: "Give this link a name so you can tell it apart later."
    assert_select ".share-composer .input--error"
    assert_equal 0, Share.count
  end

  # ---- the panel (SPEC §8.10) ------------------------------------------

  test "the person panel shows the invite link and the week sentence" do
    share, = Share.mint!(name: "Mum", kind: "person")

    get profile_path(panel: share.id)

    assert_select ".share-panel__title", text: "Send Mum an invite"
    assert_select ".share-panel__lead", text: "Send this to Mum however you like. Opening it " \
      "once gives them everything they need to start seeing your glucose. If nobody opens it " \
      "within a week, the invite turns itself off."
    assert_select ".share-panel .share-field__value",
                  text: %r{\A#{Regexp.escape(Diaberry.origin.sub(%r{\Ahttps?://}, ""))}/i/[a-z2-9]{16}\z}
    assert_no_match(%r{https?://}, css_select(".share-panel .share-field__value").to_s)
  end

  test "the device panel shows Address and Password with their notes" do
    share, token = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")

    get profile_path(panel: share.id)

    assert_select ".share-panel__title", text: "Set up Kitchen display"
    assert_select ".share-panel .share-field__label", text: "Address"
    assert_select ".share-panel .share-field__value", text: share.display_address
    assert_select ".share-panel .meta", text: "Your device may call this the Nightscout URL."
    assert_select ".share-panel .share-field__label", text: "Password"
    assert_select ".share-panel .share-field__value", text: token
    assert_select ".share-panel .meta",
                  text: "Paste this in the box called Token. If the app only has an API secret box, use that instead."
  end

  test "the footer speaks about a device or a person" do
    device, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
    get profile_path(panel: device.id)

    assert_select ".share-panel__footer", text: /This device can read your glucose, your insulin and your carbs\. Your notes and tags stay yours\./
    assert_select ".share-panel__footer", text: /You can disconnect this device whenever you like/

    person, = Share.mint!(name: "Mum", kind: "person")
    get profile_path(panel: person.id)

    assert_select ".share-panel__footer", text: /They can read your glucose, your insulin and your carbs\./
    assert_select ".share-panel__footer", text: /You can disconnect this person whenever you like/
  end

  test "Set it up from another device replaces the fields with a QR" do
    share, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")

    post setup_link_share_path(share)
    assert_redirected_to profile_path(panel: share.id, setup: "qr")
    follow_redirect!

    assert_equal 1, RevealLink.where(kind: "share_setup").count
    assert_select ".share-qr path"
    assert_select ".share-panel .meta", text: "Point the other device's camera at this. " \
      "It carries the address and the password together."
    assert_select ".share-panel .share-field__label", text: "Address", count: 0
    assert_select "a", text: "Hide this"
  end

  test "the Link tab shows the self-link URL" do
    share, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
    post setup_link_share_path(share)

    get profile_path(panel: share.id, setup: "link")

    assert_select ".share-panel .share-field__value", text: %r{\A[^/]+/d/[a-z2-9]{16}\z}
    assert_select ".share-panel .meta", text: "Message this to yourself. Opening it on the " \
      "other device shows the address and the password there, so you never type either one."
  end

  test "reopening the setup view reuses the unrevealed link" do
    share, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")

    post setup_link_share_path(share)
    first = RevealLink.find_by(kind: "share_setup")

    post setup_link_share_path(share)

    assert_equal 1, RevealLink.where(kind: "share_setup").count
    assert_equal first.id, RevealLink.find_by(kind: "share_setup").id

    # Once it has been opened it is spent, so the next one is a new link.
    first.reveal!("some-browser")
    post setup_link_share_path(share)

    assert_equal 1, RevealLink.where(kind: "share_setup").count
    assert_not_equal first.id, RevealLink.find_by(kind: "share_setup").id
  end

  # The section without the panel, fetched into the frame the panel lives in:
  # closing it is not a page visit, so it needs no anchor to come back to.
  test "the panel closes to the section, inside its frame" do
    share, = Share.mint!(name: "Mum", kind: "person")

    get profile_path(panel: share.id)

    assert_select "a.dialog__close[href=?]", profile_path
    assert_select "turbo-frame#sharing .share-panel"
  end

  test "Sidecar shows the prompt, never the list" do
    Share.mint!(name: "Mum", kind: "person")
    @user.update!(source_mode: "sidecar")

    get profile_path

    assert_select ".sharing-prompt"
    assert_select ".share-row", count: 0
    assert_no_match(/Mum/, response.body)
  end
end
