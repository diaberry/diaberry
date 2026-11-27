# What edition this is, when it last changed and when it was last checked, read
# from the two files under storage/updater — never from a request: the app
# checks nothing over the network (SPEC §8.8 item 7, §13.4).
#
# status.json is the host-side updater's, written from outside after every run
# (and once by the installer, so a new install has one from its first minute):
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
# proved itself — so only the updater can say which one it follows. Without
# it, the answer depends on where this copy runs: in production (every image
# the project ships) it is a Stable one, because that is what an install
# nobody has switched is; anywhere else (a checkout, the test suite) it is a
# Dev one. A missing or garbled file is not an error, and with no installed
# marker there is simply no date to show.
#
# About has three lines when something is reporting to this copy:
#
#   Stable version 3.0.4
#   Updated 20 November 2026, 2:27 pm
#   Checked last night
#
# The third is the updater's own checked_at, not the date of the last new
# version, so a month without a release still reads as a working install. A
# copy no updater has ever written for has no third line, and that absence
# is the tell (docs/guide/operating.md).
module Updater
  class Status
    FILE = "updater/status.json".freeze
    INSTALLED_FILE = "updater/installed.json".freeze
    # The three a status file can say. Anything else — missing, garbled, a
    # result from a future version — means no updater has ever run here.
    RESULTS = %w[up_to_date updated_from update_failed].freeze
    # The two channels the updater follows (SPEC §13.4), and the label for a
    # copy that is not in production: a checkout, a local server, the tests.
    EDITIONS = { "stable" => "Stable version", "edge" => "Edge version" }.freeze
    DEV = "Dev version".freeze
    # The updater runs nightly, so a check older than this means it has not
    # run for a few nights. The third line then says when, as a fact and not
    # an alarm: "Last checked on 22 November".
    STALE_AFTER = 3.days
    # The failure sentence's subject, from `DayWords`' kinds; a date reads
    # "The update on 12 August" and is built where it is used.
    SUBJECTS = {
      this_morning: "This morning's update", today: "Today's update", last_night: "Last night's update"
    }.freeze

    def self.read(root: Rails.root.join("storage"), production: Rails.env.production?)
      status = parse(root.join(FILE))
      installed = parse(root.join(INSTALLED_FILE))
      new(result: status["result"], detail: status["detail"], channel: status["channel"],
          checked_at: time(status["checked_at"]), updated_at: time(installed["at"]),
          production: production)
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

    def initialize(result:, detail:, channel:, checked_at:, updated_at:, production: Rails.env.production?)
      @result = result
      @detail = detail
      @channel = channel
      @checked_at = checked_at
      @updated_at = updated_at
      @production = production
    end

    # Whether the host-side updater has ever written here.
    def updater? = RESULTS.include?(@result)

    # "Stable version", "Edge version" or "Dev version" — the first line of
    # About, ahead of the version number. Dev is for a copy that is not in
    # production and has no updater: a developer's own. A production copy
    # nothing has reported to (a container started by hand) is Stable, and so
    # is one whose status file names no channel or one this version does not
    # know.
    def edition
      return DEV unless updater? || @production

      EDITIONS.fetch(@channel) { EDITIONS["stable"] }
    end

    # The second line, in the user's own clock: "Updated 1 January 2026,
    # 13:20". Nil when no version has ever been stamped on this volume.
    def updated_line
      return if @updated_at.nil?

      local = @updated_at.in_time_zone(Current.zones.zone_at(Time.current))
      "Updated #{local.strftime('%-d %B %Y')}, " \
        "#{Clock.time(local.hour * 60 + local.min)}"
    end

    # The third line: "Checked last night", or "Last checked on 22 November"
    # once the updater has not been heard from for STALE_AFTER. Nil when
    # nothing reports to this copy, when the time is unreadable, and after a
    # failed run, whose own sentence already says when. A time in the future
    # (a clock that ran ahead) is not stale.
    def checked_line
      return unless checked?

      "#{stale? ? 'Last checked' : 'Checked'} #{when_words.first}"
    end

    # What follows "Checked" when the check is recent and the last run did not
    # fail ("last night"), and nil otherwise: a stale check or a failed run has
    # its own line, and a copy nothing reports to has none. It is the phrase
    # the combined backup line borrows, "Backup made last night (updates
    # checked last night)", so that line only ever says what "Checked" would.
    def checked_words
      when_words.first if checked? && !stale?
    end

    # The one thing the updater can say that the user has to hear. Every other
    # outcome is already told by the lines above. It says what is true and
    # what is not at stake: the old version is still running, and the data is
    # safe (not "untouched" — the new version's migrations may have run before
    # its health check failed, and the old one was put back without restoring
    # the snapshot, which is kept).
    def failure_line
      return unless @result == "update_failed"

      "#{when_words.last} didn't go through. You're still on #{Diaberry::VERSION} " \
        "and your data is safe. It tries again tonight. Details: docker logs diaberry"
    end

    private

    # A check there is something to say about: an updater reported, with a
    # readable time, and the run did not fail (a failed run's own sentence says
    # when).
    def checked? = updater? && !@checked_at.nil? && @result != "update_failed"

    # A time in the future (a clock that ran ahead) is not stale.
    def stale? = Time.current - @checked_at > STALE_AFTER

    # Where checked_at falls on the user's own calendar, said two ways from one
    # decision (`DayWords`): the phrase that follows "Checked" ("this morning",
    # "last night", "on 12 August"), and the subject of the failure sentence. A
    # missing time has no phrase, only the subject.
    def when_words
      return [ nil, "The latest update" ] if @checked_at.nil?

      phrase, kind = DayWords.for(@checked_at)
      [ phrase, SUBJECTS.fetch(kind) { "The update #{phrase}" } ]
    end
  end
end
