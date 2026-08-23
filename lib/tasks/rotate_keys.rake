namespace :diaberry do
  desc "Re-encrypt every 🔒 column with keys derived from SECRET_KEY_BASE, leaving Rails credentials behind"
  task rotate_keys: :environment do
    quiet = ENV["QUIET"].present?
    say = ->(line = "") { puts line unless quiet }

    # The derived keys come from secret_key_base, and that must be the
    # explicit SECRET_KEY_BASE the install will boot from afterwards. When the
    # environment variable is set it always wins (all environments), so the
    # derivation source survives the credentials' removal. Without it, a
    # `secret_key_base` sitting *inside* the credentials file would be the
    # source — and it disappears with the master key, stranding every row
    # this task just rewrote. Refuse both ways to fall into that.
    if ENV["SECRET_KEY_BASE"].blank? &&
        (Rails.env.production? || Rails.application.credentials.secret_key_base.present?)
      abort <<~MSG
        SECRET_KEY_BASE is not set, so there is nothing safe to rotate to.
        (Without it, the keys would be derived from a secret that lives in
        the credentials file this rotation is leaving behind.)

        Generate one and put it in the app's environment first:

          openssl rand -hex 64

        Then run this task again with it set. The app boots from that value
        alone once the rotation is done, so keep it exactly as safe as you
        kept config/master.key.
      MSG
    end

    derived = Diaberry.derived_encryption_keys
    booted = ActiveRecord::Encryption.config

    if booted.has_primary_key? && Array(booted.primary_key) == [ derived[:primary_key] ]
      say.call "Every 🔒 column is already encrypted with the keys derived from"
      say.call "SECRET_KEY_BASE — nothing to rotate."
      next
    end

    # Build the exact keys the two schemes use. Old: whatever this boot runs
    # on (the credentials keys, on an install being migrated). New: the same
    # derivation the initializer applies when no credentials keys exist, so
    # what this task writes is byte-for-byte what the next boot expects.
    key_length = ActiveRecord::Encryption.cipher.key_length
    derive_key = ->(password, salt) do
      secret = ActiveSupport::KeyGenerator.new(password, hash_digest_class: booted.hash_digest_class)
                                          .generate_key(salt, key_length)
      ActiveRecord::Encryption::Key.new(secret)
    end

    old_keys = Array(booted.primary_key).map { |password| derive_key.call(password, booted.key_derivation_salt) }
    new_key = derive_key.call(derived[:primary_key], derived[:key_derivation_salt])

    # A provider that decrypts with either generation and encrypts with the
    # new one (KeyProvider encrypts with the last key), so a rotation that was
    # interrupted or is re-run just carries on.
    rotation = ActiveRecord::Encryption::KeyProvider.new(old_keys + [ new_key ])

    Rails.application.eager_load!
    models = ActiveRecord::Base.descendants.reject(&:abstract_class?)
                               .select { |model| model.encrypted_attributes.present? }
                               .sort_by(&:name)

    say.call
    say.call "Re-encrypting every 🔒 column with keys derived from SECRET_KEY_BASE."
    say.call "One transaction — an interruption leaves everything as it was."
    say.call

    ActiveRecord::Base.transaction do
      models.each do |model|
        rows = 0
        ActiveRecord::Encryption.with_encryption_context(key_provider: rotation) do
          model.find_each do |record|
            record.encrypt
            rows += 1
          end
        end
        say.call "  #{model.name}: #{rows} #{"row".pluralize(rows)}"
      end
    end

    say.call
    say.call "Done. The credentials keys are no longer in use. To finish:"
    say.call
    say.call "  1. Remove RAILS_MASTER_KEY from the app's environment, and move"
    say.call "     config/master.key off the server if this install has one."
    say.call "  2. Restart the app. It now boots from SECRET_KEY_BASE alone —"
    say.call "     while the master key is still present, the old credentials"
    say.call "     keys win and the freshly rotated columns will not decrypt."
    say.call
    say.call "SECRET_KEY_BASE is now the value your backups are useless without."
    say.call "Keep it somewhere that is neither this server nor the backups."
    say.call
  end
end
