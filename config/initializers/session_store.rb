# The session cookie needs a lifetime of its own. Rails' default writes it with
# no Expires, which makes it a *browser-session* cookie: the browser is entitled
# to throw it away when the browsing session ends, and does — on macOS when the
# window closes, and on iOS every time the system evicts a home-screen web app
# from memory. The app has always intended thirty days, has always enforced
# thirty days server-side, and never got to: the cookie carrying the proof was
# gone first, so every open asked for the passkey again.
#
# Same duration as Device::MAX_AGE, from one constant, because a cookie that
# outlives the gate is a pointless round trip and one that dies first is this
# bug again. Nothing else is set: `secure` comes from force_ssl in production
# and would break every test that speaks http, and SameSite=Lax is already the
# default (SPEC §6.1).
Rails.application.config.session_store :cookie_store,
                                       key: "_diaberry_session",
                                       expire_after: Diaberry::SESSION_MAX_AGE
