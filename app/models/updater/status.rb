# What the host-side updater last did, read from the one bridge it has into
# the app: storage/updater/status.json, written from outside after every run
# and read locally here — never a network request from this process
# (SPEC §13.4). The file is
#
#   { "checked_at": iso8601, "running_version": "0.3.1",
#     "result": "up_to_date" | "updated_from" | "update_failed",
#     "detail": "...", "updated_epoch": 173... }
#
# where detail carries the old version after an update, and updated_epoch
# lets the updater keep "updated from" on show for a few days of no-op runs.
# A missing or garbled file is not an error — it just means updates are
# manual here.
module Updater
  class Status
    FILE = "updater/status.json".freeze
    # No file means no updater has ever run here: a bare `docker run`, or an
    # install that said `--no-auto-update`. A label rather than a sentence
    # (a maintainer decision) — the explanation it used to carry sent people back to
    # the install script, which is the long way round when `diaberry-update
    # --on` is the short one, and neither belongs on a line about what version
    # this is.
    MANUAL = "Manual Update Version".freeze
    # The three a status file can say. Anything else — missing, garbled, a
    # result from a future version — is manual.
    RESULTS = %w[up_to_date updated_from update_failed].freeze

    def self.read(root: Rails.root.join("storage"))
      raw = JSON.parse(File.read(root.join(FILE)))
      new(result: raw["result"], detail: raw["detail"],
          checked_at: Time.zone.parse(raw["checked_at"].to_s))
    rescue StandardError
      new(result: nil, detail: nil, checked_at: nil)
    end

    def initialize(result:, detail:, checked_at:)
      @result = result
      @detail = detail
      @checked_at = checked_at
    end

    # Whether an update could have happened here at all. The About line's
    # "no update button, on purpose" belongs to the installs where one could
    # have: a manual install gets the label and nothing after it.
    def manual? = !RESULTS.include?(@result)

    def line
      case @result
      when "up_to_date"
        "It updates itself — last checked #{when_phrase}, up to date."
      when "updated_from"
        "Updated from #{@detail.presence || "the previous version"} #{when_phrase} — quietly, as intended."
      when "update_failed"
        "An update failed #{when_phrase} — it will retry tonight. Details: docker logs diaberry"
      else
        MANUAL
      end
    end

    private

    # The voice of the About line, not a timestamp: "this morning",
    # "last night", "on 12 August".
    def when_phrase
      return "recently" if @checked_at.nil?

      date = @checked_at.to_date
      if date == Date.current
        @checked_at.hour < 12 ? "this morning" : "today"
      elsif date == Date.current - 1
        "last night"
      else
        "on #{date.strftime('%-d %B')}"
      end
    end
  end
end
