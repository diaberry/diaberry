module Backup
  # Whether the nightly backup is happening, as Profile → About and the warning
  # card on Profile say it (SPEC §8.8 item 7, §13.3). It reads local files and
  # nothing else, like `Updater::Status`: the newest archive in the backups
  # directory, by modification time, its name and its time, and, for the key
  # card, the kind of key it was locked with, which age writes in the clear at
  # the head of the file (`Backup::Key`). Never what is inside it, and never the
  # date in its name (that comes from the container's clock, which is UTC, and
  # the pre-update snapshot rewrites a day's archive at 04:xx).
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
  #
  # **A host with no terminal is the other way in** (`hosted`, from
  # `Backup::Hosted.on?`, SPEC §13.3): there the app makes the backup itself
  # and the person makes its key on a screen, so Profile can speak without an
  # updater and its words name that screen instead of a command. It has one
  # more state to tell apart, because the first backup is made straight after
  # the key is kept: *no archive yet, key kept a moment ago* is a copy that is
  # on its way and says nothing, while *no archive, key kept days ago* is a
  # copy that is failing and has never made one (`:never`).
  class Status
    # The nightly timer runs once a day, so three days is two nights missed.
    # The same limit the updater's check has.
    STALE_AFTER = 3.days
    NONE_LINE = "No backup yet. Run diaberry-backup on the server to start nightly backups.".freeze
    WITH_POST_QUANTUM = " with post-quantum encryption".freeze

    def self.read(updater:, hosted: false, directory: Account::Copies.backups_dir)
      path, made_at = newest(directory)
      new(made_at: made_at, updater: updater, hosted: hosted, key: path && Key.of(path),
          key_kept_at: hosted ? Recipient.kept_at : nil)
    end

    # The newest archive as [path, time], or nil for a directory that is
    # missing, unreadable or empty. A file that disappears between listing and
    # reading (the nightly prune) is skipped.
    def self.newest(directory)
      Account::Copies.archives(directory).filter_map { |path| (time = mtime(path)) && [ path, time ] }.max_by(&:last)
    rescue SystemCallError
      nil
    end

    def self.newest_time(directory) = newest(directory)&.last

    def self.mtime(path)
      File.mtime(path)
    rescue SystemCallError
      nil
    end

    # `key` is what `Backup::Key` made of the newest archive: :classical,
    # :post_quantum, or nil when it cannot say.
    attr_reader :made_at, :key

    # `key_kept_at` is when a host with no terminal kept its public key
    # (`Backup::Recipient.kept_at`), and is nil for any other host.
    def initialize(made_at:, updater:, key: nil, hosted: false, key_kept_at: nil)
      @made_at = made_at
      @updater = updater ? true : false
      @hosted = hosted ? true : false
      @key_kept_at = key_kept_at
      @key = key
    end

    def hosted? = @hosted

    def state
      return :none if made_at.nil?

      stale? ? :stale : :fresh
    end

    # Why Profile should warn, or nil: backups are not on, have stopped, or (on
    # a host with no terminal only) were switched on days ago and never made
    # one. Only a copy with something to point at says it: the command that
    # fixes it, or the screen that does (see the class comment).
    def attention
      return unless @updater || @hosted

      case state
      when :stale then :stale
      when :none then none_attention
      end
    end

    def needs_attention? = !attention.nil?

    # Whether Profile should offer a post-quantum key: the backups are working
    # and the newest was locked with a classical one. Never while they are not
    # (that is the louder card's business), never for a key this app cannot
    # place, and on the same gate as the other card, because the command it
    # names (`diaberry-backup --new-key`) is the installer's. An old key keeps
    # working, so this is an offer and not a warning (SPEC §13.3).
    def key_upgrade? = @updater && state == :fresh && key == :classical

    # The one thing the card on Profile has to say, or nil: :none, :never and
    # :stale are the backups themselves, and win over :key.
    def notice_kind = attention || (:key if key_upgrade?)

    # The backup's own line, or nil when there is nothing to say: no archive
    # and no updater reporting. "made", not "backed up": the archive is still
    # on the same disk as the diary. A fresh one locked with a post-quantum key
    # says so, and only that one: a classical key, a key this app cannot place
    # and an archive that is stale say nothing of the kind (SPEC §8.8 item 7).
    def line
      case state
      when :fresh then "Backup made #{when_words}#{WITH_POST_QUANTUM if key == :post_quantum}"
      when :stale then "Last backup made #{when_words}"
      else none_line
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

    # No archive at all. A host with no terminal has not made its key yet
    # (:none), or has made it and waited long enough for a night to pass
    # (:never), or has made it only just and its first backup is on the way
    # (nil: nothing to say yet). Any other host is :none.
    def none_attention
      return :none unless @hosted
      return :none if @key_kept_at.nil?

      :never if Time.current - @key_kept_at > STALE_AFTER
    end

    def none_line
      return (NONE_LINE if @updater) unless @hosted

      case none_attention
      when :none then I18n.t("backup.hosted.about.none")
      when :never then I18n.t("backup.hosted.about.never")
      end
    end
  end
end
