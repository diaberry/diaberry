require "test_helper"

# Signing another device out. A session used to be an encrypted cookie and
# nothing else, which cannot be listed or cancelled one device at a time — so
# the only lever was a line on the user that cut every other device at once, and
# only as a side effect of deleting a passkey. Each session is now a Device row,
# and deleting the row is the revocation (SPEC §6.1).
#
# Every test here runs two real cookie jars, because one jar cannot tell the
# difference between "revoked" and "signed out".
class SessionRevocationTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey
    Current.user = @user
    sign_in_with_passkey            # this device
    @phone = open_session
    sign_in_with_passkey(on: @phone) # the other one
  end

  def add_second_passkey
    credential = WebAuthn::Credential.from_create(
      WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
        .create(challenge: WebAuthn::Credential.options_for_create(user: { id: "x", name: "x" }).challenge)
    )
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Second device")
  end

  def phone_device = Device.order(:id).last

  test "two sign-ins are two devices" do
    assert_equal 2, @user.devices.count
    get profile_path
    assert_select ".device-row", 2
    assert_select ".device-row__here", text: /this device/
  end

  # The whole point: your stolen Mac, signed out from your phone, with your own
  # session untouched.
  test "revoking one device stops that one and leaves this one alone" do
    delete device_path(phone_device)

    assert_redirected_to profile_path
    assert_equal 1, @user.devices.count

    @phone.get diary_path
    assert_equal 302, @phone.response.status
    assert_equal new_session_path, URI.parse(@phone.response.location).path

    get diary_path
    assert_response :success
  end

  test "the device in your hand cannot revoke itself here" do
    delete device_path(Current.user.devices.order(:id).first)

    assert_redirected_to profile_path
    assert_match(/this device/, flash[:alert])
    assert_equal 2, @user.devices.count
  end

  test "signing out my other devices leaves exactly this one" do
    third = open_session
    sign_in_with_passkey(on: third)
    assert_equal 3, @user.devices.count

    delete devices_path

    assert_equal 1, @user.devices.count
    get diary_path
    assert_response :success

    [ @phone, third ].each do |other|
      other.get diary_path
      assert_equal 302, other.response.status
    end
  end

  # Removing a credential ends the sessions it opened, and only those.
  test "removing a passkey signs out the devices that used it" do
    second = add_second_passkey
    # A third device, signed in with that second credential. The row records
    # which passkey let it in, which is what makes this precise.
    other_device = Device.create!(user: @user, passkey: second, name: "Windows PC",
                                  authenticated_at: Time.current, last_seen_at: Time.current)

    delete passkey_path(second), params: { credential: passkey_proof }

    assert_redirected_to profile_path
    assert_not Device.exists?(other_device.id), "the credential's own sessions should end with it"
    assert_equal 2, @user.devices.count, "the two devices on the surviving passkey stay"
    assert_match(/1 device signed in with it/, flash[:notice])
  end

  # The device doing the removing has just proved itself; bouncing it would be
  # theatre, even when it is the credential being removed.
  test "removing the passkey you are signed in with keeps you signed in" do
    add_second_passkey

    delete passkey_path(@user.passkeys.first), params: { credential: passkey_proof }

    assert_redirected_to profile_path
    get diary_path
    assert_response :success
    assert_nil Current.user.devices.find_by(id: Device.order(:id).first.id)&.passkey,
               "the surviving device should simply have no credential named"
  end

  test "a refused attempt to remove the last passkey signs nobody out" do
    delete passkey_path(@user.passkeys.first), params: { credential: passkey_proof }

    assert_equal 1, @user.passkeys.count
    assert_equal 2, @user.devices.count

    @phone.get diary_path
    assert_equal 200, @phone.response.status
  end

  test "signing in again after a revocation works" do
    delete devices_path

    sign_in_with_passkey(on: @phone)

    @phone.get diary_path
    assert_equal 200, @phone.response.status
    assert_equal 2, @user.devices.count
  end
end
