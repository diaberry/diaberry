require "test_helper"

# Production boots from a single SECRET_KEY_BASE and derives the Active Record
# Encryption keys from it (SPEC §6.3). The derivation is a contract with every
# 🔒 column ever written: if it drifts — a different digest, salt string,
# iteration count, length or encoding — existing installs lose their data on
# the next deploy. So the first test pins golden values, computed once and
# never to change.
class DerivedEncryptionKeysTest < ActiveSupport::TestCase
  GOLDEN = {
    primary_key: "2d049954f757aa75f16262c3fa33bace8b3abf1b2a8e36b18ac3828aea66aae8",
    deterministic_key: "10929885708e0e8c78bb15553bd1c6cc98f68fdee79772260a48b997eb261d08",
    key_derivation_salt: "59e5e516f854e19059b64f3c36590659fe1da35dbe6c4560a06d2207bf5f356d"
  }.freeze

  test "the derivation never drifts" do
    assert_equal GOLDEN, Diaberry.derived_encryption_keys("diaberry-golden-test-secret")
  end

  test "each secret gets its own keys, and each key its own value" do
    keys = Diaberry.derived_encryption_keys("another secret")
    assert_not_equal GOLDEN, keys
    assert_equal 3, keys.values.uniq.length
  end

  test "a 🔒 column round-trips under keys derived the way a boot derives them" do
    derived = Diaberry.derived_encryption_keys("a fresh install's secret_key_base")

    # The same key construction the default pipeline performs from the three
    # config values (DerivedSecretKeyProvider + the global derivation salt).
    secret = ActiveSupport::KeyGenerator.new(derived[:primary_key],
                                             hash_digest_class: ActiveRecord::Encryption.config.hash_digest_class)
                                        .generate_key(derived[:key_derivation_salt],
                                                      ActiveRecord::Encryption.cipher.key_length)
    provider = ActiveRecord::Encryption::KeyProvider.new(ActiveRecord::Encryption::Key.new(secret))

    ActiveRecord::Encryption.with_encryption_context(key_provider: provider) do
      user = create_user(name: "Round Trip")
      assert_equal "Round Trip", User.find(user.id).name
    end
  end
end
