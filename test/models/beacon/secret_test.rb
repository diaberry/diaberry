require "test_helper"

class Beacon::SecretTest < ActiveSupport::TestCase
  test "tokens use only the 32-symbol alphabet" do
    100.times do
      token = Beacon::Secret.token

      assert_equal 16, token.length
      assert_match(/\A[abcdefghijkmnpqrstuvwxyz23456789]{16}\z/, token)
    end

    assert_equal 32, Beacon::ALPHABET.chars.uniq.length
    assert_no_match(/[l o 0 1]/, Beacon::ALPHABET)
  end

  test "matches? is false for nil" do
    password = Beacon::Secret.password
    sha1, sha512 = Beacon::Secret.wire_forms(password)
    stored = { sha1_form_digest: Beacon::Secret.digest(sha1),
               sha512_form_digest: Beacon::Secret.digest(sha512) }

    assert_not Beacon::Secret.matches?(nil, **stored)
    assert_not Beacon::Secret.matches?("", **stored)
    assert_not Beacon::Secret.matches?("   ", **stored)
    assert Beacon::Secret.matches?(sha1, **stored)
  end
end
