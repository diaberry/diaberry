# What edition this is and when it last changed, read from the two files under
# storage/updater — never from a request: the app checks nothing over the
# network (SPEC §8.8 item 7, §13.4).
#
# status.json is the host-side updater's, written from outside after every run:
#
#   { "checked_at": iso8601, "running_version": "0.3.1", "channel": "stable" | "edge",
#     "result": "up_to_date" | "updated_from" | "update_failed",
#     "detail": "...", "updated_epoch": 173... }
#
# installed.json is the image's own, written by the entrypoint the first time
# a version boots on this volume:
#
#   { "version": "2.0.1", "at": iso8601 }
#
# The image cannot know its channel — :stable is byte-for-byte the :edge that
# proved itself — so only the updater can say which one it follows. A missing
# or garbled file is not an error: with no updater at all this is a dev copy,
# and with no installed marker there is simply no date to show.
module Updater
  class Status
    FILE = "updater/status.json".freeze
    INSTALLED_FILE = "updater/installed.json".freeze
    # The three a status file can say. Anything else — missing, garbled, a
    # result from a future version — means no updater has ever run here.
    RESULTS = %w[up_to_date updated_from update_failed].freeze
    # The two channels the updater follows (SPEC §13.4), and the label for a
    # copy nothing updates: a checkout, or an image run by hand.
    EDITIONS = { "stable" => "Stable version", "edge" => "Edge version" }.freeze
    DEV = "Dev version".freeze

    def self.read(root: Rails.root.join("storage"))
      status = parse(root.join(FILE))
      installed = parse(root.join(INSTALLED_FILE))
      new(result: status["result"], detail: status["detail"], channel: status["channel"],
          checked_at: time(status["checked_at"]), updated_at: time(installed["at"]))
    end

    def self.parse(path)
      raw = JSON.parse(File.read(path))
      raw.is_a?(Hash) ? raw : {}
    rescue StandardError
      {}
    end

    def self.time(value)
      Time.zone.parse(value.to_s)
    rescue StandardError
      nil
    end

    attr_reader :updated_at

    def initialize(result:, detail:, channel:, checked_at:, updated_at:)
      @result = result
      @detail = detail
      @channel = channel
      @checked_at = checked_at
      @updated_at = updated_at
    end

    # Whether the host-side updater has ever written here. Without it there is
    # no channel to speak of, so the copy is a dev one.
    def updater? = RESULTS.include?(@result)

    # "Stable version", "Edge version" or "Dev version" — the first line of
    # About, ahead of the version number. An updater older than the channel
    # field writes none, and it followed stable: that was the only default.
    def edition
      return DEV unless updater?

      EDITIONS.fetch(@channel) { EDITIONS["stable"] }
    end

    # The second line, in the user's own clock: "Last updated on 1 January
    # 2026, 13:20". Nil when no version has ever been stamped on this volume.
    def updated_line
      return if @updated_at.nil?

      local = @updated_at.in_time_zone(Current.zones.zone_at(Time.current))
      "Last updated on #{local.strftime('%-d %B %Y')}, " \
        "#{Clock.time(local.hour * 60 + local.min)}"
    end

    # The one thing the updater can say that the user has to hear. Every other
    # outcome is already told by the two lines above (a maintainer decision: the
    # sentences about quiet updates were too long for what they said).
    def failure_line
      return unless @result == "update_failed"

      "An update failed #{when_phrase} — it will retry tonight. Details: docker logs diaberry"
    end

    private

    # The voice of the About line, not a timestamp: "this morning",
    # "last night", "on 12 August".
    def when_phrase
      return "recently" if @checked_at.nil?

      local = @checked_at.in_time_zone(Current.zones.zone_at(@checked_at))
      date = local.to_date
      if date == Current.today
        local.hour < 12 ? "this morning" : "today"
      elsif date == Current.today - 1
        "last night"
      else
        "on #{date.strftime('%-d %B')}"
      end
    end
  end
end
