require "test_helper"

# The page a person opens when someone asks them to look out for them
# (SPEC §8.10). Nobody signed in is ever on the other side of it.
class Beacon::InvitePageTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user(name: "Mia Molvik", timezone: "UTC", source_mode: "default")
    Current.user = @user
    @share, = Share.mint!(name: "Mum", kind: "person")
    @token = @share.invite.token
  end

  # ---- the rule ---------------------------------------------------------

  test "a GET never spends the invite" do
    # WhatsApp, iMessage and Slack all fetch a link to build a preview.
    10.times { get "/i/#{@token}" }

    assert_response :success
    assert_nil @share.invite.reload.revealed_at
    assert_select "h1", text: "Mia Molvik asked you to look out for them."
  end

  test "the intro names the owner with neutral pronouns" do
    get "/i/#{@token}"

    assert_select ".invite__body", text: "You would see their glucose, their insulin and " \
      "their carbs, on an app on your own phone. You cannot change any of it, and they can " \
      "stop it whenever they like."
    assert_select "button", text: "Show me what to do"
    assert_select ".invite__note", text: "This page only opens once, so open it when you have " \
      "your phone with you."
    # No address before the reveal: a preview fetch must learn nothing.
    assert_no_match(/#{@share.token}/, response.body)
  end

  test "reveal binds the browser and shows address and password" do
    reveal!

    assert_redirected_to invite_path(link_token: @token)
    follow_redirect!

    assert_select "h1", text: "Two things and you're done."
    assert_select ".link-field__value", text: @share.display_address
    assert_select ".link-field__value", text: @share.password
    assert_predicate @share.invite.reload, :revealed?
  end

  test "the same browser re-reads the details within fifteen minutes" do
    reveal!

    travel 14.minutes
    get "/i/#{@token}"

    assert_select "h1", text: "Two things and you're done."
    assert_select ".link-field__value", text: @share.display_address
  end

  test "another browser reads used" do
    reveal!

    other = open_session
    other.get "/i/#{@token}"

    assert_includes other.response.body, "This invite has already been used."
    assert_no_match(/#{@share.token}/, other.response.body)
  end

  test "after fifteen minutes the same browser reads ran out" do
    reveal!

    travel 16.minutes
    get "/i/#{@token}"

    assert_select "h1", text: "This invite ran out."
    assert_no_match(/#{@share.token}/, response.body)
  end

  test "an unopened invite reads ran out after a week" do
    travel 8.days

    get "/i/#{@token}"

    assert_select "h1", text: "This invite ran out."
  end

  test "a wrong token reads ran out" do
    get "/i/wrongwrongwrong1"

    assert_response :success
    assert_select "h1", text: "This invite ran out."
  end

  test "both closed states say nothing has gone wrong" do
    travel 8.days
    get "/i/#{@token}"

    assert_select ".invite__reassure", text: "Nothing has gone wrong with Mia. Invites close " \
      "themselves so their details cannot sit in an old message forever."
  end

  test "revealing an already-revealed invite from another browser does nothing" do
    reveal!
    first_revealed = @share.invite.reload.revealed_at
    assert_not_nil first_revealed

    other = open_session
    other.post reveal_invite_path(link_token: @token)

    assert_equal first_revealed, @share.invite.reload.revealed_at
  end

  # ---- what the page is ------------------------------------------------

  test "store links open in a new tab" do
    reveal!
    follow_redirect!


    assert_select "a[target=_blank][rel=noopener]", count: 3
    assert_select "a[href=?]", "https://apps.apple.com/us/app/zukka/id6743448282", text: /Zukka/
    assert_select "a[href=?]",
                  "https://play.google.com/store/apps/details?id=se.cornixit.nightwatch",
                  text: /Nightwatch/
  end

  test "the page is no-store, no-referrer, noindex" do
    get "/i/#{@token}"

    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_equal "noindex", response.headers["X-Robots-Tag"]
  end

  test "the token never reaches the log" do
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)

    get "/i/#{@token}"

    assert_no_match(/#{Regexp.escape(@token)}/, captured.string)
    assert_match(/link_token=\[FILTERED\]/, captured.string)
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end


  private

  def reveal!(token = @token)
    post reveal_invite_path(link_token: token)
  end

  private

  def reveal!(token = @token)
    post reveal_invite_path(link_token: token)
  end
end
