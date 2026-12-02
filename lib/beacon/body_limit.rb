module Beacon
  # The doors take no body over two megabytes (SPEC §5.10), and this says so
  # before anything has read one.
  #
  # It used to be a `before_action`, which is too late to save anything: Rails
  # builds the request's filtered parameters for its log line before the first
  # filter runs, and that parses the whole JSON document. Measured on the audit
  # machine that was about 1.3 s of one Puma process per megabyte, from a
  # caller with no credential at all, and a log line a few times the size of
  # the body. A refusal that comes after the work is only a polite way of
  # doing it.
  #
  # So this sits first in the stack and answers from the header. Puma fills in
  # CONTENT_LENGTH itself once it has put a chunked body together, so a request
  # that leaves the header out does not slip past. Defined here, and required
  # from `config/application.rb`, for the same reason `TokenToQuery` is: a
  # middleware is built before `lib/` is autoloadable.
  #
  # The answer is the one the doors' own controllers give, field for field, so
  # nothing a client reads has changed. It is not logged: a flood of these is
  # not something to spend disk on, and Thruster's access log still shows the 413.
  class BodyLimit
    MAX_BYTES = 2 * 1024 * 1024

    # `/api/*` (both write doors and the handshake), `/b/<token>/…` (the read
    # door) and the socket.io probe follower apps make. Anything else is a page
    # of the app, with limits of its own (a photo, a .berry).
    DOORS = %r{\A/(?:api|b|socket\.io)(?:/|\z)}

    REFUSAL = '{"status":413,"message":"Payload Too Large"}'.freeze
    HEADERS = {
      "content-type" => "application/json; charset=utf-8",
      "content-length" => REFUSAL.bytesize.to_s,
      "cache-control" => "no-store",
      "referrer-policy" => "no-referrer",
      "x-robots-tag" => "noindex"
    }.freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      return [ 413, HEADERS.dup, [ REFUSAL ] ] if DOORS.match?(env["PATH_INFO"].to_s) && env["CONTENT_LENGTH"].to_i > MAX_BYTES

      @app.call(env)
    end
  end
end
