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
    [ "Trio", "Loop", "AndroidAPS", "Other AID System" ].each do |app|
      assert_select ".source__apps .chip", text: app
    end
    assert_select "form[action=?]", source_mode_path
    assert_select "button", text: "Read from a Nightscout instead"
  end

  test "the plaintext password is rendered only in the response that minted it" do
    default_mode
    credential = UploadCredential.sole

    patch upload_credential_path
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

  test "the reveal button is absent when the password is not on the page" do
    default_mode

    get profile_path(manage: 1)

    assert_select "[data-action*='reveal#show']", count: 0
  end

  test "rotating refuses the old password at the model" do
    old = default_mode

    patch upload_credential_path

    assert_nil UploadCredential.authenticate(Digest::SHA1.hexdigest(old))
    assert_not_nil UploadCredential.sole.rotated_at
  end

  test "the AID picker changes the help sentence" do
    default_mode

    {
      "trio" => "In Trio: Settings → Services → Nightscout.",
      "loop" => "In Loop: Settings → Services → Nightscout.",
      "androidaps" => "For now, run AndroidAPS alongside your Nightscout.",
      "other" => "Wherever your app asks to connect Nightscout."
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
