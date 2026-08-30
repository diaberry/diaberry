module Beacon
  # The pages a link opens: an invite, a device setup, an upload setup
  # (SPEC §8.10).
  #
  # Nobody is signed in on the other side of these. They are opened by a
  # parent on their own phone, or by the owner on a screen in the kitchen, and
  # the only thing that authorises them is the token in the URL - which
  # `Beacon::TokenToQuery` has already moved out of the path by the time this
  # runs, so nothing logs it.
  #
  # `ActionController::Base` rather than `API`, because these are pages with a
  # form on them: they need CSRF, a layout and the view helpers. What they do
  # not need is the `Authentication` concern, and they deliberately do not
  # include it - there is no account behind them and no session to hold.
  class PageController < ActionController::Base
    layout "plain"

    allow_browser versions: :modern

    # A link is a guess away from another link, and there are only so many
    # guesses worth allowing from one address in a minute.
    rate_limit to: 10, within: 1.minute, with: -> { head :too_many_requests }

    before_action :no_store

    private

    # Nothing on these pages should ever sit in a cache, a history entry or a
    # referrer header: what they show is a working credential.
    def no_store
      response.headers["Cache-Control"] = "no-store"
      response.headers["Referrer-Policy"] = "no-referrer"
      response.headers["X-Robots-Tag"] = "noindex"
    end

    # One cookie per link, so opening a second invite on the same phone does
    # not unbind the first.
    def cookie_name(link) = "reveal_#{link.token_digest.first(12)}"

    def browser_key(link) = cookies.signed[cookie_name(link)]

    # The deliberate tap, and the only thing that spends a link. Binds it to
    # this browser for the grace period, so going to the App Store and coming
    # back does not lose the details.
    def bind!(link)
      key = SecureRandom.hex(16)
      link.reveal!(key)
      cookies.signed[cookie_name(link)] = {
        value: key, httponly: true, secure: request.ssl?, same_site: :lax,
        expires: RevealLink::GRACE.from_now
      }
    end

    def owner = @owner ||= User.sole_user
  end
end
