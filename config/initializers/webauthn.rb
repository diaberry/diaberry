# Passkeys are the only way in: no passwords, no email flows, no OAuth
# (SPEC §6.1). The origin must match the address in the browser's location
# bar, because WebAuthn binds every credential to it — and there can be only
# one: the gem derives the relying-party id from the origin, and stops doing so
# the moment a second is allowed.
#
# APP_ORIGIN is that address, and in production the installer always sets it.
# In development the server is usually reached at localhost — unless it has
# been opened to a tailnet with RAILS_DEVELOPMENT_HOSTS so a phone can reach
# it, in which case the browser is on that name over HTTPS and that is where
# the passkeys have to be made. Left at localhost, every passkey made over the
# tailnet was refused as `OriginVerificationError` and the screen could only
# say "could not be verified" (a user report).
origin =
  ENV["APP_ORIGIN"].presence ||
  if Rails.env.development? && ENV["RAILS_DEVELOPMENT_HOSTS"].present?
    "https://#{ENV["RAILS_DEVELOPMENT_HOSTS"].split(",").first.strip}"
  else
    "http://localhost:3000"
  end

WebAuthn.configure do |config|
  config.allowed_origins = [ origin ]
  config.rp_name = "Diaberry"
  config.credential_options_timeout = 120_000
end
