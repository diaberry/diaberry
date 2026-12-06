require "test_helper"

# The three things a signed-in device cannot do on the strength of its session
# alone: carry off the archive, remove a way in, erase the account. A thirty-day
# session is what makes this necessary — someone holding an unlocked phone can
# read your glucose, and should not be able to walk away with five years of it
# or lock you out of it (SPEC §6.1).
class FreshPasskeyTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey
    Current.user = @user
    sign_in_with_passkey
  end

  def second_passkey
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Other device")
  end

  # An assertion from a passkey this account never registered: what someone
  # gets by picking the wrong one from the list their browser offers.
  def stranger_assertion
    stranger = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    post options_session_path
    challenge = response.parsed_body["challenge"]
    stranger.create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    stranger.get(challenge: challenge).to_json
  end

  # The buttons are far down a long page, so the refusal is said under them and
  # not in the flash at the top (SPEC 8.8 item 6): back to the section, on the
  # span that was picked.
  test "the archive needs the device in your hand, and says so under the buttons" do
    post csv_export_path(span: "14")
    assert_redirected_to profile_path(span: "14", anchor: "export")
    assert_match(/needs your passkey/, flash[:export_error])
    assert_nil flash[:alert], "not in the page's flash at the top"

    # The full backup says it in its own card, which is where its password is.
    post berry_export_path(span: "all")
    assert_redirected_to profile_path(span: "all", anchor: "export")
    assert_match(/needs your passkey/, flash[:lock_error])
    assert_equal "export", flash[:lock_from]
  end

  # The card comes back open with the sentence in it, because that is where the
  # person is and where the next try is made, on the chip that was picked.
  test "a refused full backup is said inside its card, which comes back open, on the chip that was picked" do
    post berry_export_path(span: "30"), params: { credential: stranger_assertion }
    assert_redirected_to profile_path(span: "30", anchor: "export")
    follow_redirect!

    assert_select "#lock-export:not([hidden]) .field-error[role=alert]:not([hidden])",
                  text: "That passkey is not registered here. Use the one you signed in with."
    assert_select ".export__downloads + .field-error", count: 0
    assert_select ".chip[aria-pressed=true]", text: "1 month"
  end

  test "the wrong passkey is told so, right under the download buttons" do
    post csv_export_path(span: "14"), params: { credential: stranger_assertion }
    assert_redirected_to profile_path(span: "14", anchor: "export")
    follow_redirect!

    assert_select ".export__downloads + .field-error[role=alert]",
                  text: "That passkey is not registered here. Use the one you signed in with."
    assert_select ".notice--alert", count: 0
    assert_select ".chip[aria-pressed=true]", text: "2 weeks"

    get profile_path(span: "14")
    assert_select ".field-error[role=alert]", text: /not registered here/, count: 0
  end

  test "the archive downloads with a fresh assertion" do
    readings = csv_export("readings.csv", span: "14")

    assert_response :success
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert_match(/date,time,glucose,unit/, readings)
  end

  test "erasing the account needs it too, typed word and all" do
    delete account_path, params: { confirm: "DELETE" }

    assert_redirected_to profile_path(anchor: "danger")
    assert_match(/needs your passkey/, flash[:danger_error])
    assert User.exists?, "the account should still be here"
  end

  # The dialog comes back open with the sentence in it, not a banner at the top.
  test "a refused erase comes back as the open dialog with the sentence inside it" do
    delete account_path, params: { confirm: "DELETE", credential: stranger_assertion }
    follow_redirect!

    assert_select "#danger dialog[open] .field-error[role=alert]:not([hidden])",
                  text: "That passkey is not registered here. Use the one you signed in with."
    assert_select ".notice--alert", count: 0

    get profile_path
    assert_select "#danger dialog[open]", count: 0
    assert_select "#danger dialog form[action=?] .field-error[hidden]", account_path, count: 1
  end

  # The copy offered inside the delete dialog must not throw the dialog away
  # when it is refused: the person is part way through leaving.
  test "a refused copy from the delete dialog comes back as the open dialog" do
    post berry_export_path(from: "danger"), params: { credential: stranger_assertion }
    assert_redirected_to profile_path(anchor: "danger")
    follow_redirect!

    assert_select "#danger dialog[open] .field-error[role=alert]:not([hidden])",
                  text: "That passkey is not registered here. Use the one you signed in with."
    assert_select ".export__downloads + .field-error", count: 0
    assert User.exists?, "asking for a copy deletes nothing"
  end

  test "removing a passkey needs it" do
    second_passkey

    delete passkey_path(@user.passkeys.first)

    assert_equal 2, @user.passkeys.count
    assert_redirected_to profile_path(anchor: "passkeys")
    assert_match(/needs your passkey/, flash[:passkey_error])
    assert_equal @user.passkeys.first.id, flash[:passkey_error_for]
    assert_nil flash[:alert], "said under the row, not in the banner at the top"
  end

  # Under the row whose cross was pressed and no other, with the wrong passkey named.
  test "a refused removal is said under its own row" do
    second_passkey
    first, other = @user.passkeys.order(:id).to_a

    delete passkey_path(other), params: { credential: stranger_assertion }
    follow_redirect!

    assert_select ".passkey-row", 2
    assert_select ".passkey-row .field-error:not([hidden])", 1
    assert_select ".passkey-row:has(.passkey-row__name span)", text: /Other device/ do
      assert_select ".field-error:not([hidden])", text: "That passkey is not registered here. Use the one you signed in with."
    end
    assert_select ".passkey-row .field-error[hidden]", 1, "the other row's slot stays empty and hidden"
    assert_select ".notice--alert", count: 0
    assert_equal first.id, @user.passkeys.order(:id).first.id
  end

  # The refusal that has nothing to do with identity comes first: being asked
  # for a fingerprint and then told it was never possible is two steps for one
  # no.
  test "the only passkey is refused before anything is asked of your device" do
    delete passkey_path(@user.passkeys.first)

    assert_match(/only passkey/, flash[:passkey_error])
  end

  test "a proof cannot be replayed" do
    proof = passkey_proof

    post csv_export_path(span: "14"), params: { credential: proof }
    assert_response :success

    post csv_export_path(span: "14"), params: { credential: proof }
    assert_redirected_to profile_path(span: "14", anchor: "export"),
                         "the challenge is spent, so the second one must fail"
  end

  test "a credential that is not registered here proves nothing" do
    post csv_export_path(span: "14"), params: { credential: stranger_assertion }

    assert_redirected_to profile_path(span: "14", anchor: "export")
  end

  # The other two things this protects speak where they are pressed, each in its
  # own place, and say the same true thing about a passkey that is not ours.
  test "erasing the account with someone else's passkey says it is not registered here" do
    delete account_path, params: { confirm: "DELETE", credential: stranger_assertion }

    assert_redirected_to profile_path(anchor: "danger")
    assert_match(/not registered here/, flash[:danger_error])
    assert User.exists?
  end

  # The options ask for user verification, so the server checks it happened: a
  # passkey that only noticed a touch has not shown it is you (SPEC §6.1).
  test "an assertion the authenticator did not verify proves nothing" do
    post options_session_path
    unverified = fake_authenticator.get(challenge: response.parsed_body["challenge"], user_verified: false)

    post csv_export_path(span: "14"), params: { credential: unverified.to_json }

    assert_redirected_to profile_path(span: "14", anchor: "export")
    assert_match(/needs your passkey/, flash[:export_error])
  end

  # ---- adding a passkey ------------------------------------------------------
  # A passkey is a way in, and one added by a stranger on a signed-in device
  # survives revoking every device and removing the old passkeys: it also passes
  # every check above. So registering one is proved by one already here, in the
  # same request: one assertion in `proof`, the new credential in `credential`,
  # each against its own challenge (SPEC §6.1).
  #
  # The one exception is a device a recovery link opened, which may have nothing
  # it can prove with: the old passkey is on the phone that was lost.

  def origin = WebAuthn.configuration.allowed_origins.first

  # What the page does: the proof's options first, then the registration's.
  def adding_proof(client = fake_authenticator)
    post proof_options_passkeys_path
    client.get(challenge: response.parsed_body["challenge"]).to_json
  end

  def a_new_passkey
    post options_passkeys_path
    WebAuthn::FakeClient.new(origin).create(challenge: response.parsed_body["challenge"]).to_json
  end

  def sign_in_by_recovery_link
    delete session_path
    get recovery_path(Recovery.mint(@user))
  end

  test "adding a passkey needs one you already have, and adds nothing without it" do
    post passkeys_path, params: { credential: a_new_passkey }

    assert_redirected_to profile_path
    assert_match(/needs your passkey/, flash[:alert])
    assert_equal 1, @user.passkeys.count
  end

  test "with one you already have, a new passkey is added" do
    proof = adding_proof
    credential = a_new_passkey

    post passkeys_path, params: { credential: credential, proof: proof }

    assert_redirected_to profile_path
    assert_equal 2, @user.passkeys.count
  end

  test "a passkey that is not registered here cannot vouch for a new one" do
    stranger = WebAuthn::FakeClient.new(origin)
    post options_passkeys_path
    stranger.create(challenge: response.parsed_body["challenge"])
    proof = adding_proof(stranger)

    post passkeys_path, params: { credential: a_new_passkey, proof: proof }

    assert_match(/not registered here/, flash[:alert])
    assert_equal 1, @user.passkeys.count
  end

  test "a new passkey the authenticator did not verify is not registered" do
    proof = adding_proof
    post options_passkeys_path
    credential = WebAuthn::FakeClient.new(origin).create(challenge: response.parsed_body["challenge"],
                                                          user_verified: false)

    post passkeys_path, params: { credential: credential.to_json, proof: proof }

    assert_match(/could not be added/, flash[:alert])
    assert_equal 1, @user.passkeys.count
  end

  test "a proof is spent on use: it cannot vouch for a second passkey" do
    proof = adding_proof
    post passkeys_path, params: { credential: a_new_passkey, proof: proof }
    assert_equal 2, @user.passkeys.count

    post passkeys_path, params: { credential: a_new_passkey, proof: proof }

    assert_match(/needs your passkey/, flash[:alert])
    assert_equal 2, @user.passkeys.count
  end

  test "the registration's own challenge is not the proof's: one cannot stand in for the other" do
    post options_passkeys_path
    credential = WebAuthn::FakeClient.new(origin).create(challenge: response.parsed_body["challenge"])
    proof = fake_authenticator.get(challenge: response.parsed_body["challenge"]).to_json

    post passkeys_path, params: { credential: credential.to_json, proof: proof }

    assert_match(/needs your passkey/, flash[:alert])
    assert_equal 1, @user.passkeys.count
  end

  test "the proof's options are for a signed-in account only" do
    delete session_path

    post proof_options_passkeys_path

    assert_not_equal 200, response.status
  end

  test "a device a recovery link opened can add a passkey with nothing to prove" do
    sign_in_by_recovery_link

    post passkeys_path, params: { credential: a_new_passkey }

    assert_redirected_to profile_path
    assert_equal 2, @user.passkeys.count
  end

  test "but only for a little while, and it is told what to do when that has run out" do
    sign_in_by_recovery_link

    travel 31.minutes do
      post passkeys_path, params: { credential: a_new_passkey }

      assert_match(/recovery/i, flash[:alert])
      assert_equal 1, @user.passkeys.count
    end
  end

  test "a device that was detached from its passkey long ago is not a recovery device" do
    @user.devices.update_all(passkey_id: nil, authenticated_at: 2.hours.ago)

    post passkeys_path, params: { credential: a_new_passkey }

    assert_equal 1, @user.passkeys.count
  end

  test "the add button runs the proof first on a device with a passkey behind it, and not on a recovery one" do
    get profile_path

    assert_select "[data-controller=webauthn][data-webauthn-proof-url-value=?]", proof_options_passkeys_path do
      assert_select "input[name=proof][data-webauthn-target=proof]"
      assert_select "input[name=credential][data-webauthn-target=credential]"
    end

    sign_in_by_recovery_link
    get profile_path

    assert_select "[data-controller=webauthn] form[action=?]", passkeys_path
    assert_select "[data-webauthn-proof-url-value]", count: 0
    assert_select "input[name=proof]", count: 0
  end

  # ---- the password an AID uploads with -----------------------------------
  # A new password is a new way to read the whole archive, from anywhere, and it
  # outlives the session that asked for it: signing that device out afterwards
  # takes nothing back. So every route that ends with one on the page asks for
  # the device in your hand, the export's own reason (SPEC §6.1).

  def password_in_use
    _credential, password = UploadCredential.mint!(claimed: true)
    @user.update!(source_mode: "default", aid_app: "trio")
    password
  end

  def door_opens_for?(password) = UploadCredential.authenticate(Digest::SHA1.hexdigest(password)).present?

  test "a new password needs the device in your hand, and changes nothing without it" do
    old = password_in_use

    patch upload_credential_path, params: { self: "qr" }

    assert_redirected_to profile_path(manage: 1, self: "qr")
    assert_match(/needs your passkey/, flash[:source_note])
    assert door_opens_for?(old), "the old password still opens the door"
    assert_nil UploadCredential.sole.rotated_at
    assert_nil RevealLink.find_by(kind: "upload_setup"), "no link was minted to carry a new one"
  end

  test "a passkey that is not registered here says so, in the panel, and changes nothing" do
    old = password_in_use

    patch upload_credential_path, params: { credential: stranger_assertion }

    assert_redirected_to profile_path(manage: 1)
    assert_match(/not registered here/, flash[:source_note])
    assert door_opens_for?(old)
  end

  test "with the device in your hand the password is changed" do
    old = password_in_use

    patch upload_credential_path, params: { credential: passkey_proof }

    assert_redirected_to profile_path(manage: 1)
    assert_not door_opens_for?(old)
    assert_not_nil UploadCredential.sole.rotated_at
  end

  test "the first password cannot be minted on a session alone" do
    post upload_credential_path

    assert_redirected_to profile_path(manage: 1)
    assert_match(/needs your passkey/, flash[:source_note])
    assert_not UploadCredential.exists?
  end

  test "switching to Default would mint the first password, so it needs the device in your hand" do
    patch source_mode_path, params: { source_mode: "default" }

    assert_redirected_to profile_path(manage: 1)
    assert_match(/needs your passkey/, flash[:source_note])
    assert_predicate @user.reload, :sidecar?
    assert_not UploadCredential.exists?, "nothing was minted, so nothing can be shown"
    assert_nil flash[:upload_password]

    patch source_mode_path, params: { source_mode: "default", credential: passkey_proof }

    assert_predicate @user.reload, :default_mode?
    assert UploadCredential.exists?
    assert flash[:upload_password].present?
  end

  test "switching to Default when a password already exists mints nothing, so asks for nothing" do
    UploadCredential.mint!(claimed: true)

    patch source_mode_path, params: { source_mode: "default" }

    assert_predicate @user.reload, :default_mode?
    assert_nil flash[:upload_password]
  end

  test "switching back to Sidecar asks for nothing" do
    password_in_use

    patch source_mode_path, params: { source_mode: "sidecar" }

    assert_predicate @user.reload, :sidecar?
  end

  test "the buttons that end in a new password carry the passkey ceremony" do
    password_in_use

    get profile_path(manage: 1)
    assert_select "[data-controller=webauthn][data-webauthn-kind-value=get] form[action=?]", upload_credential_path do
      assert_select "input[name=credential][data-webauthn-target=credential]"
      assert_select "button[data-action='webauthn#start']", text: "Replace"
    end

    get profile_path(manage: 1, self: "qr")
    assert_select "[data-controller=webauthn] form[action=?]", upload_credential_path do
      assert_select "input[name=self][value=qr]"
      assert_select "button", text: "Make a new password"
    end
  end

  test "the switch to Default asks for the passkey only while there is no password to reuse" do
    get profile_path
    assert_select "[data-controller=webauthn] form[action=?]", source_mode_path do
      assert_select "input[name=source_mode][value=default]"
      assert_select "button", text: "Connect your AID app directly to Diaberry"
    end

    UploadCredential.mint!(claimed: true)
    get profile_path

    assert_select "[data-controller=webauthn] form[action=?]", source_mode_path, count: 0
    assert_select "form[action=?] button", source_mode_path, text: "Connect your AID app directly to Diaberry"
  end

  # Every one of these is a session away from a stranger: the routing gate
  # answers first, so nobody is ever asked to prove whose device it is.
  test "with no session at all the gate answers, not the passkey check" do
    delete session_path

    post csv_export_path(span: "14")

    assert_redirected_to new_session_path
  end
end
