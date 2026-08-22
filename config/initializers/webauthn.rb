# Passkeys are the only way in: no passwords, no email flows, no OAuth
# (SPEC §6.1). APP_ORIGIN must match the address the browser uses, because
# WebAuthn binds credentials to it.
WebAuthn.configure do |config|
  config.allowed_origins = [ ENV.fetch("APP_ORIGIN") { "http://localhost:3000" } ]
  config.rp_name = "Diaberry"
  config.credential_options_timeout = 120_000
end
