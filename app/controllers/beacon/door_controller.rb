module Beacon
  # What both doors share (SPEC §5.10, §5.11).
  #
  # `ActionController::API`, deliberately: no session, no CSRF, no layout, no
  # `Authentication` concern. These are the only surfaces in Diaberry a browser
  # never visits and the only ones reachable without a passkey, so the less of
  # the web stack they carry the smaller the thing to reason about.
  class DoorController < ActionController::API
    include ActionController::RateLimiting

    # Loop's first connect can be a dozen thousand-document POSTs plus a delete
    # per document, so this is high enough not to bite a real client and low
    # enough to stop a loop that has lost its mind.
    MAX_BODY_BYTES = 2.megabytes

    before_action :refuse_a_flood
    before_action :refuse_an_oversized_body
    after_action :no_store

    rescue_from JSON::ParserError, ActionController::ParameterMissing do
      render_status(400, "Bad Request")
    end

    def not_found = render_status(404, "Not Found")

    private

    # Every response, including the failures: nothing here is ever worth
    # keeping, and a cached 401 would be a locked door somebody could not
    # unlock by fixing their password.
    def no_store
      response.headers["Cache-Control"] = "no-store"
      response.headers["Referrer-Policy"] = "no-referrer"
      response.headers["X-Robots-Tag"] = "noindex"
    end

    def refuse_a_flood
      return unless FailureCounter.locked_out?(request.remote_ip)

      render_status(429, "Too Many Requests")
    end

    def refuse_an_oversized_body
      return if request.content_length.to_i <= MAX_BODY_BYTES

      render_status(413, "Payload Too Large")
    end

    # The body as the client sent it, never through strong parameters: what
    # goes into `raw` and comes back in the echo has to be the client's own
    # document, field for field.
    def payload
      @payload ||= begin
        raw = request.raw_post
        raw.blank? ? nil : JSON.parse(raw)
      end
    end

    def documents = Array.wrap(payload)

    def render_status(code, message, extra = {})
      no_store
      render json: { "status" => code, "message" => message }.merge(extra), status: code
    end

    def render_json(object, status: :ok)
      no_store
      render json: object, status: status
    end
  end
end
