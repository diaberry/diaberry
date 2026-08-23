# Encrypted columns must never silently fall back to reading plaintext: if a
# 🔒 column ever holds unencrypted data, that is a bug worth failing on rather
# than papering over (SPEC §6.3).
Rails.application.config.active_record.encryption.support_unencrypted_data = false

# Nothing encrypted is queried by equality, so every 🔒 column uses
# non-deterministic encryption — the default — and gets a fresh nonce each time.

module Diaberry
  # The three Active Record Encryption secrets, derived from secret_key_base,
  # so that production boots from the single injected SECRET_KEY_BASE with no
  # credentials ceremony (SPEC §6.3). Every parameter is pinned rather than
  # left to a framework default because this derivation is permanent: change
  # any of it and every 🔒 column ever written under it becomes unreadable.
  # A test holds golden values against exactly that.
  def self.derived_encryption_keys(secret_key_base = Rails.application.secret_key_base)
    generator = ActiveSupport::KeyGenerator.new(
      secret_key_base, iterations: 1000, hash_digest_class: OpenSSL::Digest::SHA256
    )
    %i[primary_key deterministic_key key_derivation_salt].index_with do |name|
      generator.generate_key("diaberry/active_record_encryption/#{name}", 32).unpack1("H*")
    end
  end
end

# Keys set explicitly win: the test environment pins public throwaway keys,
# and Rails credentials (`db:encryption:init`) are how installs predating the
# derived scheme still boot. Derived keys only fill an absence, so an install
# that has both stays on its credentials until `bin/rails diaberry:rotate_keys`
# re-encrypts it (README, "Leaving the master key behind").
encryption = Rails.application.config.active_record.encryption
if encryption.primary_key.blank? &&
    Rails.application.credentials.dig(:active_record_encryption, :primary_key).blank?
  Diaberry.derived_encryption_keys.each { |name, key| encryption[name] = key }
end
