require "net/http"

module Nightscout
  # One PORO around Net::HTTP. Nightscout API v1 is used throughout because it
  # is the one version every instance speaks, including Heroku-era ones
  # (SPEC §5.1).
  class Client
    TIMEOUT = 15
    PAGE_SIZE = 1000
    MAX_REDIRECTS = 2

    # Some Nightscout builds ignore `count` and return the whole collection —
    # potentially years of entries in one body. Read in chunks and refuse past
    # this, rather than parsing a few hundred MB of JSON inside the one Puma
    # process a 512 MB VPS has (SPEC §11).
    MAX_BODY_BYTES = 20 * 1024 * 1024

    # The general entries endpoint is preferred; the sgv-typed one is a
    # fallback for instances where it is the only one that answers
    # (see Capabilities).
    ENTRIES_PATH = "/api/v1/entries.json".freeze
    SGV_ENTRIES_PATH = "/api/v1/entries/sgv.json".freeze

    # Access tokens look like "reader-1a2b3c4d5e6f7a8b" on cgm-remote-monitor
    # and "noc_<random>" on Nocturne; API secrets are passphrases and look like
    # neither. Guessing wrong is survivable — try_status flips and retries on a
    # 401 — but only on an instance that refuses the wrong scheme. A
    # default-readable instance answers 200 either way, so a wrong guess sticks
    # and only surfaces later, when the owner locks the instance down and every
    # sync starts failing (lib/reference/NIGHTSCOUT-DATA.md §1).
    TOKEN_SHAPE = /\A(?:[a-z0-9_.-]+-[0-9a-f]{8,}|noc_[a-z0-9_-]{16,})\z/i

    # How a client that was asked to retry (`retry_pauses:`) waits between
    # tries: two retries, after two seconds and after six, so three tries in
    # all and eight seconds of waiting at the most (SPEC §5.4). Only the history
    # import asks for it. The poll and the sweep do not: their timing is tuned
    # (SPEC §5.5), and asking again would stretch a poll that failed.
    RETRY_PAUSES = [ 2, 6 ].freeze

    # How a pause is taken. A seam, so that no test has to wait for real.
    class_attribute :pause, instance_writer: false, default: ->(seconds) { sleep(seconds) }

    attr_reader :auth_kind
    attr_accessor :entries_path

    def initialize(url:, secret: nil, auth_kind: nil, entries_path: ENTRIES_PATH, retry_pauses: [])
      @url = url.to_s.sub(%r{/+\z}, "")
      @secret = secret.presence
      @auth_kind = auth_kind.presence || guess_auth_kind
      @entries_path = entries_path
      @retry_pauses = retry_pauses
    end

    def status = get("/api/v1/status.json")

    # Nightscout filters entries on `date`, an epoch in milliseconds. Passing
    # nil for either bound leaves that side unfiltered, which is how the
    # one-large-page strategy asks for everything.
    def entries(from:, to:, count: PAGE_SIZE)
      query = { "count" => count }
      # The typed endpoint needs no type filter; the general one does.
      query["find[type]"] = "sgv" if @entries_path == ENTRIES_PATH
      query["find[date][$gte]"] = ms(from) if from
      query["find[date][$lt]"] = ms(to) if to
      get(@entries_path, query)
    end

    # Treatments filter on `created_at`, an ISO 8601 string.
    def treatments(from:, to:, count: PAGE_SIZE)
      query = { "count" => count }
      query["find[created_at][$gte]"] = iso(from) if from
      query["find[created_at][$lt]"] = iso(to) if to
      get("/api/v1/treatments.json", query)
    end

    # What the loop said was on board (SPEC §5.8). Filters on `created_at` like
    # treatments, and is the one collection both servers filter properly:
    # cgm-remote-monitor reads it from source, and Nocturne honours it live
    # (lib/reference/NIGHTSCOUT-DATA.md §2, §9). So there is nothing to probe
    # here, and the importer never asks for this collection without a window.
    def devicestatus(from:, to:, count: PAGE_SIZE)
      query = { "count" => count }
      query["find[created_at][$gte]"] = iso(from) if from
      query["find[created_at][$lt]"] = iso(to) if to
      get("/api/v1/devicestatus.json", query)
    end

    def profiles = get("/api/v1/profile.json")

    # Does this URL and secret work? Returns the auth kind that did, and
    # remembers it, or raises Unauthorized / Unreachable.
    def verify!
      try_status
      @auth_kind
    end

    private

    def guess_auth_kind
      return nil if @secret.nil?
      @secret.match?(TOKEN_SHAPE) ? "token" : "api_secret"
    end

    # On a 401 the other scheme is tried once, and whichever worked is kept
    # (SPEC §5.2).
    def try_status
      status
    rescue Unauthorized
      raise if @secret.nil?
      @auth_kind = @auth_kind == "token" ? "api_secret" : "token"
      status
    end

    def get(path, query = {}, redirects_left: MAX_REDIRECTS)
      uri = build_uri(path, query)
      asking_again { fetch(uri, redirects_left:) }
    end

    # Only for what is `Transient`: a request that got no answer, or an answer
    # that says the server could not just then. Every other error is raised at
    # once, because asking again cannot change it.
    def asking_again
      pauses = @retry_pauses.dup
      begin
        yield
      rescue Transient
        pause = pauses.shift or raise
        self.class.pause.call(pause)
        retry
      end
    end

    def fetch(uri, redirects_left:)
      response, body = perform(uri)

      case response
      when Net::HTTPSuccess          then parse(body)
      when Net::HTTPUnauthorized, Net::HTTPForbidden
        raise Unauthorized, "Nightscout said the secret is wrong."
      # Before the redirect branch: Ruby files 304 under Net::HTTPRedirection,
      # and it carries no Location - so chasing it would re-fetch the same URL
      # until the hop budget ran out and report a redirect loop. Nothing here
      # sends If-Modified-Since, so a 304 means a cache in front of the instance
      # is answering a question we did not ask
      # (lib/reference/NIGHTSCOUT-DATA.md §9).
      when Net::HTTPNotModified
        raise BadResponse, "Nightscout answered 304 Not Modified to a request that asked for everything."
      when Net::HTTPRedirection
        follow(response, uri, redirects_left)
      when Net::HTTPNotFound
        raise NotFound, "Nightscout does not answer at #{uri.path}."
      when Net::HTTPServerError, Net::HTTPTooManyRequests
        raise Unavailable, "Nightscout answered #{response.code}."
      else
        raise BadResponse, "Nightscout answered #{response.code}."
      end
    end

    def follow(response, uri, redirects_left)
      raise BadResponse, "Nightscout redirected too many times." if redirects_left <= 0
      target = uri.merge(response["location"].to_s)
      # The sync never follows a redirect off the configured host (SPEC §6.5),
      # and never downgrades to plaintext — the secret rides on the request.
      raise BadResponse, "Nightscout redirected somewhere else." if target.host != host
      raise BadResponse, "Nightscout redirected somewhere else." if uri.scheme == "https" && target.scheme != "https"
      fetch(target, redirects_left: redirects_left - 1)
    rescue URI::Error
      raise BadResponse, "Nightscout redirected somewhere unreadable."
    end

    def perform(uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = TIMEOUT
      http.read_timeout = TIMEOUT
      body = +""
      response = http.request(build_request(uri)) do |res|
        res.read_body do |chunk|
          body << chunk
          if body.bytesize > MAX_BODY_BYTES
            raise BadResponse, "Nightscout sent more than #{MAX_BODY_BYTES / 1_048_576} MB in one answer."
          end
        end
      end
      [ response, body ]
    # The parent classes, deliberately: SystemCallError is every Errno
    # (ECONNREFUSED, ECONNRESET, EPIPE, EHOSTUNREACH, ENETDOWN, ...), IOError
    # covers EOFError, Timeout::Error covers both Net timeouts, and
    # Net::ProtocolError covers a garbled status line. A year of real networks
    # produces all of them, and every one means the same thing here.
    rescue SystemCallError, SocketError, IOError, Timeout::Error,
           OpenSSL::OpenSSLError, Net::ProtocolError => e
      raise Unreachable, "That address didn't answer. (#{e.class.name.demodulize})"
    end

    def build_request(uri)
      request = Net::HTTP::Get.new(uri)
      request["Accept"] = "application/json"
      request["User-Agent"] = "Diaberry/#{Diaberry::VERSION}"
      request["api-secret"] = Digest::SHA1.hexdigest(@secret) if @auth_kind == "api_secret" && @secret
      request
    end

    def build_uri(path, query)
      uri = URI.parse("#{@url}#{path}")
      raise BadResponse, "That is not a web address." unless uri.is_a?(URI::HTTP)
      params = query.compact
      params["token"] = @secret if @auth_kind == "token" && @secret
      uri.query = URI.encode_www_form(params) if params.any?
      uri
    end

    def host
      URI.parse(@url).host
    rescue URI::InvalidURIError
      nil
    end

    def parse(body)
      return [] if body.blank?
      JSON.parse(body)
    rescue JSON::ParserError
      raise Unavailable, "Nightscout sent something that is not JSON."
    end

    def ms(time) = (time.to_f * 1000).round

    # `utc.iso8601` and nothing else. Nocturne parses only the `Z` form and
    # silently ignores a `+00:00` offset or a fractional-second variant — an
    # ignored filter on devicestatus turns every window into "the newest 1000
    # documents" with a 200 to say it worked
    # (lib/reference/NIGHTSCOUT-DATA.md §2, §9). cgm-remote-monitor accepts
    # both, so `Z` is the form that satisfies both.
    def iso(time) = time.utc.iso8601
  end
end
