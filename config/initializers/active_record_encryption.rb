# Encrypted columns must never silently fall back to reading plaintext: if a
# 🔒 column ever holds unencrypted data, that is a bug worth failing on rather
# than papering over (PLAN §6.3).
Rails.application.config.active_record.encryption.support_unencrypted_data = false

# Nothing encrypted is queried by equality, so every 🔒 column uses
# non-deterministic encryption — the default — and gets a fresh nonce each time.
