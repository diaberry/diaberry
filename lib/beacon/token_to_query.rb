# The two doors of Default mode, and the credentials that open them
# (SPEC §5.10, §5.11). The name is internal and stays internal - it never
# appears in a view, a flash, a log line or the README.
#
# Defined here rather than under `app/models/` because the middleware below is
# built at boot, before `lib/` or `app/` are autoloadable, and a `module Beacon`
# opened at require time would pre-empt Zeitwerk's autoload of any other file
# claiming the same namespace.
module Beacon
  # The alphabet every token and password is drawn from. Thirty-two symbols
  # with `l`, `o`, `0` and `1` left out, so a share link read aloud or copied
  # off a screen cannot become a different link (SPEC §6.6).
  ALPHABET = "abcdefghijkmnpqrstuvwxyz23456789".freeze

  # Moves a token out of the path and into the query string, before anything
  # logs the request (SPEC §6.6).
  #
  # A share link is a password that happens to live in a URL, and **Rails
  # filters query parameters, not path segments** - so `/b/<token>/api/v1/…`
  # would be written verbatim into the development log, the production log, and
  # any exception report. Rewriting it here means `Rails::Rack::Logger`, which
  # runs after this, prints `share_token=[FILTERED]`, and every controller and
  # error page downstream sees the filtered params too.
  #
  # The alternative was replacing or subclassing `Rails::Rack::Logger`, which
  # is private API. This is fifteen lines and touches nothing else.
  #
  # `REQUEST_URI` and `ORIGINAL_FULLPATH` are deliberately left alone: Rails
  # builds `filtered_path` from `PATH_INFO` plus the filtered query, so nothing
  # reads them for the log, and rewriting them would hide the real request from
  # anyone debugging with a proxy in front.
  class TokenToQuery
    SHARE = %r{\A/b/([^/]+)(/.*)?\z}
    LINK = %r{\A/(i|d|s)/([^/]+)/?\z}

    # The placeholder the token is replaced by. A rewritten path must never be
    # rewritten again: it would append a second `share_token=_`, and the last
    # one wins - so the real token would be thrown away by our own middleware.
    PLACEHOLDER = "_".freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      path = env["PATH_INFO"]

      if (match = SHARE.match(path)) && match[1] != PLACEHOLDER
        rewrite(env, "/b/_#{match[2]}", "share_token", match[1])
      elsif (match = LINK.match(path)) && match[2] != PLACEHOLDER
        rewrite(env, "/#{match[1]}/_", "link_token", match[2])
      end

      @app.call(env)
    end

    private

    def rewrite(env, path, name, token)
      env["PATH_INFO"] = path
      existing = env["QUERY_STRING"].to_s
      env["QUERY_STRING"] = existing.empty? ? "#{name}=#{token}" : "#{existing}&#{name}=#{token}"
    end
  end
end
