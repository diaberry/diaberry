require "test_helper"

class UploadCredentialTest < ActiveSupport::TestCase
  test "mint! returns a 14-character password in three groups" do
    _credential, password = UploadCredential.mint!

    assert_equal 14, password.length
    assert_match(/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/, password)
  end

  test "the plaintext is not stored anywhere on the row" do
    credential, password = UploadCredential.mint!
    sha1 = Digest::SHA1.hexdigest(password)

    credential.reload.attributes.each_value do |value|
      assert_not_equal password, value.to_s
      assert_not_equal sha1, value.to_s
    end

    raw = UploadCredential.connection.select_one(
      "SELECT sha1_form_digest, sha512_form_digest FROM upload_credentials WHERE id = #{credential.id}"
    )

    raw.each_value do |value|
      assert_no_match(/#{Regexp.escape(password)}/, value.to_s)
      assert_no_match(/#{Regexp.escape(sha1)}/, value.to_s)
    end
  end

  test "authenticate accepts the SHA1 hex of the password, upper or lower case" do
    credential, password = UploadCredential.mint!
    sha1 = Digest::SHA1.hexdigest(password)

    assert_equal credential, UploadCredential.authenticate(sha1)
    assert_equal credential, UploadCredential.authenticate(sha1.upcase)
  end

  test "authenticate accepts the SHA512 hex of the password" do
    credential, password = UploadCredential.mint!

    assert_equal credential, UploadCredential.authenticate(Digest::SHA512.hexdigest(password))
  end

  test "authenticate refuses the plaintext, an empty header and a wrong digest" do
    _credential, password = UploadCredential.mint!

    assert_nil UploadCredential.authenticate(password)
    assert_nil UploadCredential.authenticate(nil)
    assert_nil UploadCredential.authenticate("")
    assert_nil UploadCredential.authenticate(Digest::SHA1.hexdigest("some-other-password"))
  end

  test "rotate! kills the old password immediately" do
    credential, old_password = UploadCredential.mint!

    new_password = credential.rotate!

    assert_not_equal old_password, new_password
    assert_match(/\A[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}\z/, new_password)
    assert_nil UploadCredential.authenticate(Digest::SHA1.hexdigest(old_password))
    assert_equal credential, UploadCredential.authenticate(Digest::SHA1.hexdigest(new_password))
    assert_equal credential, UploadCredential.authenticate(Digest::SHA512.hexdigest(new_password))
    assert_not_nil credential.reload.rotated_at
  end

  test "a second row cannot be created" do
    UploadCredential.mint!

    error = assert_raises(ActiveRecord::RecordNotSaved) do
      UploadCredential.create!(sha1_form_digest: "a", sha512_form_digest: "b")
    end
    assert_match(/one upload password/, error.message)
    assert_equal 1, UploadCredential.count
  end

  test "mint! replaces a pending row and keeps a claimed one" do
    pending, first_password = UploadCredential.mint!

    assert_predicate pending, :pending?

    _second, second_password = UploadCredential.mint!

    assert_equal 1, UploadCredential.count
    assert_not_equal first_password, second_password
    assert_nil UploadCredential.authenticate(Digest::SHA1.hexdigest(first_password))

    UploadCredential.sole.claim!

    assert_raises(ActiveRecord::RecordNotSaved) { UploadCredential.mint! }
    assert_equal second_password, second_password
    assert_equal 1, UploadCredential.count
  end

  test "saw_upload! writes at most once a minute and keeps the last device it knew" do
    credential, _password = UploadCredential.mint!

    credential.saw_upload!(device: "Trio")
    first_seen = credential.reload.last_upload_at

    assert_not_nil first_seen
    assert_equal "Trio", credential.last_upload_device

    credential.saw_upload!(device: nil)

    assert_equal first_seen, credential.reload.last_upload_at, "a second upload inside the minute is not a write"
    assert_equal "Trio", credential.last_upload_device, "a document with no device does not forget the last one"

    travel 2.minutes do
      credential.saw_upload!(device: "loop://Mia's iPhone")

      assert_operator credential.reload.last_upload_at, :>, first_seen
      assert_equal "loop://Mia's iPhone", credential.last_upload_device
    end
  end

  # A Trio cycle posts entries first and devicestatus a second later, and only
  # the second names the device. Throttling that away meant the name was never
  # learned at all (seen against a real Trio, 2026-08-30).
  test "a device named inside the throttle window is still learned" do
    credential, _password = UploadCredential.mint!

    credential.saw_upload!
    assert_nil credential.reload.last_upload_device

    credential.saw_upload!(device: "Trio")

    assert_equal "Trio", credential.reload.last_upload_device
  end

  test "erasing the account takes the upload password with it" do
    create_user
    UploadCredential.mint!

    Account.erase!

    assert_equal 0, UploadCredential.count
  end
end
