require "test_helper"

# Switching between the two doors, both ways, without losing anything
# (SPEC §5.9).
class Beacon::ModeSwitchTest < ActiveSupport::TestCase
  setup do
    @user = create_user
    Current.user = @user
  end

  test "to_default! mints a claimed credential once" do
    password = Beacon::ModeSwitch.to_default!(@user)

    assert_predicate @user.reload, :default_mode?
    assert_match(/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/, password)
    assert_equal 1, UploadCredential.count
    assert_not_predicate UploadCredential.sole, :pending?

    Beacon::ModeSwitch.to_sidecar!(@user)

    assert_nil Beacon::ModeSwitch.to_default!(@user), "the password already given out is not reminted"
    assert_equal 1, UploadCredential.count
  end

  # Trio connected on the wizard's connect step, the person went Sidecar, and
  # later switched back from the profile. The phone holds that password, so the
  # switch makes it the account's rather than leaving a row the door refuses
  # and the panel cannot show (2026-09-10).
  test "to_default! claims a pending credential and mints nothing over it" do
    _pending, password = UploadCredential.mint!(claimed: false)

    assert_nil Beacon::ModeSwitch.to_default!(@user)
    assert_equal 1, UploadCredential.count
    assert_not_predicate UploadCredential.sole, :pending?
    assert UploadCredential.authenticate(Digest::SHA1.hexdigest(password)).present?
  end

  test "to_default! keeps the Nightscout connection reading" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    Beacon::ModeSwitch.to_default!(@user)

    assert_predicate connection.reload, :reading?
    assert_nil connection.read_until, "the overlap starts at the first upload, not at the switch"
  end

  test "first_upload_arrived! starts the seven-day overlap" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    Beacon::ModeSwitch.to_default!(@user)

    Beacon::ModeSwitch.first_upload_arrived!(@user)

    assert_in_delta 7.days.from_now, connection.reload.read_until, 5
    assert_predicate connection, :reading?

    # A second upload does not push the deadline out again.
    travel 1.day do
      Beacon::ModeSwitch.first_upload_arrived!(@user)
      assert_in_delta 7.days.from_now - 1.day, connection.reload.read_until, 5
    end
  end

  test "stop_reading! ends it now" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    Beacon::ModeSwitch.to_default!(@user)
    Beacon::ModeSwitch.first_upload_arrived!(@user)

    Beacon::ModeSwitch.stop_reading!(@user)

    assert_not connection.reload.reading?
  end

  test "to_sidecar! flips the mode and keeps shares and the credential" do
    Beacon::ModeSwitch.to_default!(@user)

    Beacon::ModeSwitch.to_sidecar!(@user)

    assert_predicate @user.reload, :sidecar?
    assert_equal 1, UploadCredential.count, "nothing is lost by trying Sidecar and coming back"
  end
end
