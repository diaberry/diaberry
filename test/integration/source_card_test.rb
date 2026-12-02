require "test_helper"

# Where my data comes from: one line that answers "is my data getting in",
# and everything else behind Manage (SPEC §8.8.4).
class SourceCardTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
  end

  test "Sidecar shows Following Nightscout and never the host" do
    @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                        api_secret: "secret", status: "ok")

    get profile_path

    assert_select ".source__name", text: "Following Nightscout"
    # The address is a credential. It belongs in the field that edits it, never
    # on the line a visitor can read over your shoulder.
    assert_no_match(/mia-cgm/, css_select(".source__line").to_s)
  end

  test "Default shows the AID name" do
    default_mode

    get profile_path

    assert_select ".source__name", text: "Trio"
  end

  test "the collapsed line carries no address and no password" do
    default_mode

    get profile_path

    line = css_select(".source__line").to_s
    assert_no_match(/#{Regexp.escape(UploadCredential.address)}/, line)
    assert_no_match(/•/, line)
    assert_select ".source__line .pill", text: "Manage"
  end

  test "Manage in Default lists Address, the masked Password, the AID picker and the switch" do
    default_mode

    get profile_path

    assert_select ".source-field__label", text: "Address"
    assert_select ".source__value", text: UploadCredential.address
    assert_select ".source-field__label", text: "Password"
    assert_select ".source__value", text: "••••••••••••"
    [ "Trio", "Loop", "AndroidAPS" ].each do |app|
      assert_select ".source__apps .chip", text: app
    end
    assert_select ".source__apps .chip", count: 3
    assert_select "form[action=?]", source_mode_path
    assert_select "button", text: "Read from a Nightscout instead"
  end

  # The questions in the order they are asked, each credential one box with its
  # button inside, and the ways out as one group of links at the foot.
  test "Manage asks which app first, then the credentials, each in one box, then the ways out" do
    default_mode

    get profile_path

    order = css_select(".source__manage > *").map { it["class"].to_s.split.first(2).join(" ") }
    assert_equal [ "connect-field source__app", "source-field connect-field", "source-field connect-field",
                   "source__switch source__switch--links" ], order

    assert_select ".source__app .connect-field__label", "Your app"
    assert_select ".source-field .connect-field__box .source__value", 2
    assert_select ".source-field .connect-field__box button", text: "Copy", count: 1
    assert_select ".source-field .connect-field__box button[title='Give me a new password']", text: "New password"
    assert_select ".source__switch--links .source-field__selflink", text: "Set it up from another device"
    assert_select ".source__switch--links button", text: "Read from a Nightscout instead"
  end

  test "the plaintext password is rendered only in the response that minted it" do
    default_mode
    credential = UploadCredential.sole

    patch upload_credential_path, params: { credential: passkey_proof }
    follow_redirect!

    password = credential.reload.attributes && flash_password
    assert_match(/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/, password)
    assert_select ".source__value", text: password
    assert_select ".field-error", text: "This is a new password. Nothing uploads until it is in your app."
    assert_select "[data-action*='reveal#show']"

    get profile_path(manage: 1)

    assert_no_match(/#{Regexp.escape(password)}/, response.body)
    assert_select ".source__value", text: "••••••••••••"
  end

  test "the password can be copied only while it is on the page" do
    default_mode

    patch upload_credential_path, params: { credential: passkey_proof }
    follow_redirect!

    assert_select ".source-field", text: /Password/ do
      assert_select "[data-copy-text-value]", 1
    end

    get profile_path(manage: 1)

    assert_select ".source-field", text: /Password/ do
      assert_select "[data-copy-text-value]", 0
    end
  end

  test "a refused Nightscout says which on the source line" do
    @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                        api_secret: "s", status: "unauthorized")

    get profile_path

    assert_select ".source__line .meta", text: "Nightscout said the secret is wrong."
    assert_no_match(/mia-cgm/, css_select(".source__line").to_s)
  end

  test "the reveal button is absent when the password is not on the page" do
    default_mode

    get profile_path(manage: 1)

    assert_select "[data-action*='reveal#show']", count: 0
  end

  # ---- set it up from another device (SPEC §8.8.4) -----------------------

  test "Manage offers to set the app up from another device" do
    default_mode

    get profile_path(manage: 1)

    assert_select "a.source-field__selflink[href=?]", profile_path(manage: 1, self: "qr"),
                  text: "Set it up from another device"
    assert_select ".selflink", false
  end

  test "with nothing to hand over the panel asks for a new password instead of showing a code" do
    default_mode

    get profile_path(manage: 1, self: "qr")

    assert_select ".selflink--ask", text: /makes a new one/
    assert_select ".selflink--ask form[action=?]", upload_credential_path do
      assert_select "input[name=self][value=qr]"
      assert_select "button", text: "Make a new password"
    end
    assert_select "svg.connect-qr", false
    assert_select ".source-field__label", false, "the fields step aside"
    assert_select "a", text: "Hide this"
    assert_nil RevealLink.find_by(kind: "upload_setup"), "nothing is minted without a password to carry"
  end

  test "making the new password comes back with the code, which opens on the new password" do
    old = default_mode

    patch upload_credential_path, params: { self: "qr", credential: passkey_proof }
    assert_redirected_to profile_path(manage: 1, self: "qr")
    follow_redirect!

    link = RevealLink.find_by(kind: "upload_setup")
    assert link.present?
    assert_select "svg.connect-qr[aria-label=?]", "A QR code that sets up Trio"
    assert_select ".connect-field__value", text: link.url.sub(%r{\Ahttps?://}, "")
    assert_select ".selflink__note", text: "This carries a new password. Nothing uploads until it is in your app."
    assert UploadCredential.authenticate_token(link.password).present?, "the link opens the door"
    assert_nil UploadCredential.authenticate_token(old), "and the old password does not"
  end

  test "a link nobody has opened is shown again without another password" do
    default_mode
    patch upload_credential_path, params: { self: "qr", credential: passkey_proof }
    follow_redirect!
    link = RevealLink.find_by(kind: "upload_setup")

    get profile_path(manage: 1, self: "link")

    assert_select "svg.connect-qr"
    assert_select ".connect-field__value", text: link.url.sub(%r{\Ahttps?://}, "")
    assert_select ".selflink--ask", false
    assert_select ".selflink__note", false, "no new password, no warning about one"
    assert_equal 1, RevealLink.where(kind: "upload_setup").count
  end

  test "rotating the password retires every setup link that carried the old one" do
    default_mode
    patch upload_credential_path, params: { self: "qr", credential: passkey_proof }
    follow_redirect!
    stale = RevealLink.find_by(kind: "upload_setup")

    patch upload_credential_path, params: { credential: passkey_proof }
    follow_redirect!

    assert_nil RevealLink.find_by(id: stale.id)
    assert_select ".selflink", false, "rotating from the field does not open the panel"
  end

  test "Sidecar has no other device to set up" do
    @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                        api_secret: "secret", status: "ok")

    get profile_path(manage: 1, self: "qr")

    assert_select ".selflink", false
    assert_select "a", text: "Set it up from another device", count: 0
  end

  test "rotating refuses the old password at the model" do
    old = default_mode

    patch upload_credential_path, params: { credential: passkey_proof }

    assert_nil UploadCredential.authenticate(Digest::SHA1.hexdigest(old))
    assert_not_nil UploadCredential.sole.rotated_at
  end

  test "the AID picker changes the help sentence" do
    default_mode

    {
      "trio" => "In Trio: Settings / Services / Nightscout.",
      "loop" => "In Loop: Settings / Services / Add Service / Nightscout.",
      "androidaps" => "In AndroidAPS: Config Builder / Synchronization / NSClientV3, with Connect to websockets off."
    }.each do |app, sentence|
      @user.update!(aid_app: app)

      get profile_path

      assert_select ".source__help", text: sentence
    end
  end

  test "Manage in Sidecar shows Address, Token and Connect" do
    get profile_path

    assert_select "label", text: /Address/
    assert_select "input[name='nightscout_connection[url]'][placeholder=?]",
                  "https://my-site.nightscout.app"
    assert_select "label", text: /Token/
    assert_select "input[name='nightscout_connection[api_secret]'][type=password][placeholder=?]",
                  "Access token"
    assert_select "input[type=submit][value=Connect]"
    assert_select "button", text: "Connect your AID app directly to Diaberry"
  end

  test "the Sidecar switch names the app once one is known" do
    @user.update!(aid_app: "loop")

    get profile_path

    assert_select "button", text: "Connect Loop directly to Diaberry"
  end

  # ---- switching modes -------------------------------------------------

  test "switching to Default shows the password once and the AID picker" do
    patch source_mode_path, params: { source_mode: "default", credential: passkey_proof }
    follow_redirect!

    assert_predicate @user.reload, :default_mode?
    password = flash_password
    assert_match(/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/, password)
    assert_select ".source__apps .chip", text: "Trio"

    get profile_path(manage: 1)

    assert_no_match(/#{Regexp.escape(password)}/, response.body)
  end

  test "switching back to Sidecar shows the Nightscout form" do
    default_mode

    patch source_mode_path, params: { source_mode: "sidecar" }
    follow_redirect!

    assert_predicate @user.reload, :sidecar?
    assert_select "input[name='nightscout_connection[url]']"
    assert_equal 1, UploadCredential.count, "the password is still there if you come back"
  end

  test "the overlap sentence and Stop reading now appear only during the overlap" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    Beacon::ModeSwitch.to_default!(@user)
    @user.update!(aid_app: "trio")

    get profile_path(manage: 1)

    assert_select ".source__overlap .meta", text: "Waiting for your first upload…"
    assert_select "button", text: "Stop reading now", count: 0

    Beacon::ModeSwitch.first_upload_arrived!(@user)
    get profile_path(manage: 1)

    assert_select ".source__overlap .meta", text: "Trio now talks to Diaberry directly. We keep " \
      "reading Nightscout for seven more days in case anything else still uploads there, then stop."
    assert_select "form[action=?]", stop_reading_source_mode_path
    assert_select "button", text: "Stop reading now"

    Beacon::ModeSwitch.stop_reading!(@user)
    get profile_path(manage: 1)

    assert_select ".source__overlap", count: 0
  end

  private

  # Returns the plaintext, which is the only moment it exists.
  def default_mode
    _credential, password = UploadCredential.mint!(claimed: true) unless UploadCredential.exists?
    @user.update!(source_mode: "default", aid_app: "trio")
    password
  end

  def flash_password
    css_select(".source__value").map(&:text).find { it.match?(/\A[a-z2-9]{4}-/) }
  end
end
