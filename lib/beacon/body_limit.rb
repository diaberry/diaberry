require "ipaddr"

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
  # nothing a client reads has changed.
  #
  # It writes one line, so a person whose app cannot upload can find out why:
  # the size and the address. Of fixed shape, so a flood costs the disk a few
  # dozen bytes a request and not a multiple of the body, and never the path:
  # on the read door that holds a share token, and `TokenToQuery`, which moves
  # it out, runs after this. The address goes through `IPAddr` for the same
  # reason, so nothing a header said can put its own words in the log.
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
      return refuse(env) if DOORS.match?(env["PATH_INFO"].to_s) && env["CONTENT_LENGTH"].to_i > MAX_BYTES

      @app.call(env)
    end

    private

    # The size is capped before it is printed: a header can name any number.
    def refuse(env)
      megabytes = [ env["CONTENT_LENGTH"].to_i, 1 << 40 ].min / 1048576.0
      Rails.logger.warn format("Beacon::BodyLimit: refused a %.1f MB body from %s (the limit is %d MB)",
                               megabytes, address(env), MAX_BYTES / 1048576)

      [ 413, HEADERS.dup, [ REFUSAL ] ]
    end

    # The address the controllers would see, as an address or not at all.
    def address(env)
      IPAddr.new(ActionDispatch::Request.new(env).remote_ip.to_s).to_s
    rescue IPAddr::Error
      "unknown"
    end
  end
end
