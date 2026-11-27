module Backup
  # Whether the nightly backup is happening, as Profile → About and the warning
  # card on Profile say it (SPEC §8.8 item 7, §13.3). It reads local files and
  # nothing else, like `Updater::Status`: the newest archive in the backups
  # directory, by modification time, and only its name and its time. Never its
  # contents, and never the date in its name (that comes from the container's
  # clock, which is UTC, and the pre-update snapshot rewrites a day's archive at
  # 04:xx).
  #
  # The state is decided here once, because two places read it and must agree:
  #
  #   :fresh  the newest archive is no more than STALE_AFTER old
  #   :stale  older than that: the timer has stopped, or the app was paused, or
  #           the disk filled
  #   :none   no archive at all
  #
  # **A line that tells the reader to run `diaberry-backup` is only for a copy
  # that has that command**, which is an install the installer made, and the
  # installer's `diaberry-update --record` writes the updater's status file on
  # every one of them (`--no-auto-update` included). So `updater` (whether an
  # updater reports to this copy, from `Updater::Status#updater?`) gates "No
  # backup yet" and the card. A container started by hand, a hosted copy and a
  # dev checkout have no such command, and with no archives they say nothing.
  # A copy with archives gets the normal line wherever it runs.
  class Status
    # The nightly timer runs once a day, so three days is two nights missed.
    # The same limit the updater's check has.
    STALE_AFTER = 3.days
    NONE_LINE = "No backup yet. Run diaberry-backup on the server to start nightly backups.".freeze

    def self.read(updater:, directory: Account::Copies.backups_dir)
      new(made_at: newest_time(directory), updater: updater)
    end

    # nil for a directory that is missing, unreadable or empty. A file that
    # disappears between listing and reading (the nightly prune) is skipped.
    def self.newest_time(directory)
      Account::Copies.archives(directory).filter_map { mtime(it) }.max
    rescue SystemCallError
      nil
    end

    def self.mtime(path)
      File.mtime(path)
    rescue SystemCallError
      nil
    end

    attr_reader :made_at

    def initialize(made_at:, updater:)
      @made_at = made_at
      @updater = updater ? true : false
    end

    def state
      return :none if made_at.nil?

      stale? ? :stale : :fresh
    end

    # Whether Profile should warn: backups are not on or have stopped, and this
    # copy has the command that fixes it (see the class comment).
    def needs_attention? = @updater && state != :fresh

    # The backup's own line, or nil when there is nothing to say: no archive
    # and no updater reporting. "made", not "backed up": the archive is still
    # on the same disk as the diary.
    def line
      case state
      when :fresh then "Backup made #{when_words}"
      when :stale then "Last backup made #{when_words}"
      else @updater ? NONE_LINE : nil
      end
    end

    # Every line About prints after the edition and the "Updated" line, in
    # order. On a normal night the check and the backup are one line, because
    # both are true of the same night; otherwise the update lines stand as they
    # always did and the backup gets its own after them. `update` is the
    # `Updater::Status`.
    def about_lines(update)
      words = update.checked_words
      return [ "#{line} (updates checked #{words})" ] if state == :fresh && words

      [ update.checked_line, update.failure_line, line ].compact
    end

    # "on 22 November" for the warning card's sub line and the stale line, which
    # are never "last night" (older than three days).
    def when_words = DayWords.for(made_at).first

    private

    def stale? = Time.current - made_at > STALE_AFTER
  end
end
