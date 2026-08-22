module Nightscout
  # The connect-time probe used by onboarding and by Profile's Connect button
  # (SPEC §5.3): verify the URL and secret, then look for any data at all.
  class Probe
    Result = Struct.new(:ok, :status, :auth_kind, :error, :empty_source, :timezone,
                        keyword_init: true) do
      def ok? = ok
      def empty_source? = empty_source
    end

    def self.run(url:, secret:) = new(url: url, secret: secret).run

    def initialize(url:, secret:)
      @url = url
      @secret = secret
    end

    def run
      client = Client.new(url: @url, secret: @secret)
      status = client.verify!
      timezone = timezone_from(client)
      newest = client.entries(from: Time.current - 10.years, to: Time.current + 1.day, count: 1)

      Result.new(ok: true, status: "ok", auth_kind: status, error: nil,
                 empty_source: Array(newest).none? { it["sgv"].present? },
                 timezone: timezone)
    rescue Unauthorized => e
      Result.new(ok: false, status: "unauthorized", error: e.message, empty_source: false)
    rescue Unreachable, BadResponse => e
      Result.new(ok: false, status: "unreachable", error: e.message, empty_source: false)
    end

    private

    def timezone_from(client)
      Array(client.profiles).first&.dig("store")&.values&.first&.dig("timezone")
    rescue Error
      nil
    end
  end
end
