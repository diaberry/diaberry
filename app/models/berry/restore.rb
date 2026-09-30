module Berry
  # Takes a .berry into an account that exists, writing what the file holds
  # (SPEC §8.12.5). Everything here runs after `Check` has passed the same
  # file, so what is written is known to be something the database will take.
  #
  # **Clean slate for what a person wrote, and never a delete for what a
  # machine wrote.** The profile, time zones, tags, questions, visits, reports,
  # experiments, ignored patterns and Therapy sheets are cleared and written
  # again with their own ids and instants, so every link between them survives
  # with no remapping. Readings, treatments, on-board samples and basal profiles
  # are added by their `source_uid` and whatever is already there stays: a week
  # of live data that arrived before the file is neither lost nor doubled
  # (B6). Nothing here ever deletes a reading.
  #
  # **Two kinds of write, for two kinds of lock.** What the person wrote is one
  # short transaction. The machine's rows go in chunks of 5,000, each its own
  # transaction, because one long write lock would make an AID's uploads fail
  # (B13, T2). A chunk that cannot be written because the database is busy is
  # tried again; one that fails otherwise stops the restore, and running it
  # again finishes it: the first kind is replaced, the second is skipped where
  # it is already there (T15).
  #
  # **The callbacks are not run, and what they would have done is done by
  # hand.** `insert_all` fires none of them, which is wanted: a restored
  # experiment is not decided again, tags and questions keep the positions the
  # file gives them, the user is not rewritten. The two things they would have
  # done are the user's `updated_at` (every page's ETag) and `Current.zones`.
  #
  # **`day` is computed, never read.** Every machine row is filed from the
  # timeline the restored zone periods make, and rows that were already there
  # are filed again if that timeline is not the one they were filed under.
  #
  # Nothing here logs or stores a value from the file, or from the diary: a
  # failure is told by its class and the phase it was in. The SQL of a failed
  # insert holds the very rows that were being written.
  class Restore
    PROGRESS_KEY = "diaberry:berry:progress".freeze
    PROGRESS_TTL = 6.hours
    # A restore that has not said anything for this long has died, however it
    # last described itself: a bar on a screen must not run with nothing moving.
    STALLED_AFTER = 10.minutes
    RETRIES = 3

    # What stopped it, with nothing of the diary in it.
    Failed = Class.new(StandardError)
    # The account was erased under it (SPEC §6.5): nothing left to write into.
    Gone = Class.new(StandardError)

    Result = Data.define(:summary, :inserted, :skipped)

    AUTHORED = RECORDS.select(&:authored?).freeze
    MACHINE = RECORDS.select(&:machine?).freeze

    class << self
      def progress = Rails.cache.read(PROGRESS_KEY)

      def running?
        now = progress
        now.present? && now[:state] == "running" && Time.current.to_f - now[:at] < STALLED_AFTER
      end

      def clear_progress = Rails.cache.delete(PROGRESS_KEY)

      # Asks for a restore of a staged file. The progress says it is running
      # *now*, before any worker has picked the job up: a screen that looked in
      # the seconds between would find nothing to report and describe something
      # else (SPEC §8.1). If no worker ever does, it stops being running after
      # `STALLED_AFTER` like any other restore that has gone quiet.
      def enqueue(blob)
        Rails.cache.write(PROGRESS_KEY, { state: "running", phase: "checking", done: 0, total: 0, at: Time.current.to_f },
                          expires_in: PROGRESS_TTL)
        BerryRestoreJob.perform_later(blob)
      end

      # Says why, in a sentence for a person. `error` is a `Refused`, or nothing
      # for a restore that stopped for a reason of its own.
      def fail!(error = nil)
        message = error.is_a?(Refused) ? error.message : I18n.t("berry.restore.failed")
        Rails.cache.write(PROGRESS_KEY, { state: "failed", phase: nil, done: 0, total: 0, at: Time.current.to_f,
                                          message: message }, expires_in: PROGRESS_TTL)
      end
    end

    def initialize(source, user: User.sole_user, now: Time.current, batch: BATCH, observer: nil)
      @source = source
      @user = user
      @now = now
      @batch = batch
      @observer = observer
      @inserted = MACHINE.to_h { [ it.type, 0 ] }
      @skipped = MACHINE.to_h { [ it.type, 0 ] }
      @days = Set.new
      @done = 0
    end

    def run
      phase(:checking) { @summary = Check.call(@source, now: @now) }
      @total = MACHINE.sum { @summary.counts.fetch(it.type) }

      remember_what_is_there
      phase(:writing) { write_what_was_written }
      phase(:filing) { write_what_was_logged }
      phase(:refiling) { refile_what_was_there }
      phase(:totals) { recompute_the_totals }
      phase(:finishing) { catch_up }

      publish(state: "done", phase: nil, done: @total, total: @total)
      Result.new(summary: @summary, inserted: @inserted, skipped: @skipped)
    rescue Gone
      self.class.clear_progress
      nil
    rescue Refused => refused
      self.class.fail!(refused)
      raise
    rescue StandardError => error
      # The class and the place, nothing else: the message of a failed insert
      # is the SQL, and the SQL is the diary.
      Rails.logger.error("Berry restore stopped in #{@phase}: #{error.class}")
      Rails.logger.error(error.backtrace.first(8).join("\n")) if error.backtrace
      self.class.fail!
      raise Failed, "#{@phase}: #{error.class}", cause: nil
    end

    private

    def phase(name)
      @phase = name
      Rails.logger.info("Berry restore: #{name}")
      publish(state: "running", phase: name.to_s, done: name == :filing ? @done : 0,
              total: name == :filing ? @total : 0)
      yield
    end

    def publish(state:, phase:, done:, total:)
      progress = { state: state, phase: phase, done: done, total: total, at: Time.current.to_f }
      Rails.cache.write(PROGRESS_KEY, progress, expires_in: PROGRESS_TTL)
      @observer&.call(progress)
    end

    # What the pre-existing rows were filed under, and how far they reach, for
    # `refile_what_was_there`. Read before anything is written.
    def remember_what_is_there
      @filed_under = filing_of(Zones::Timeline.for(@user))
      days = [ GlucoseReading, Treatment, OnBoardSample ].flat_map { [ it.minimum(:day), it.maximum(:day) ] }.compact
      @reach = days.minmax if days.any?
    end

    # What of a timeline decides which day a moment belongs to.
    def filing_of(zones) = [ zones.stretches.map { [ it.zone.name, it.from, it.to ] }, zones.holds ]

    # ---- what the person wrote -------------------------------------------

    def write_what_was_written
      rows, profile, photo = read_what_was_written

      ActiveRecord::Base.transaction do
        @user.update_columns(profile.merge(updated_at: @now))
        AUTHORED.reverse_each { it.model.delete_all }
        AUTHORED.each { |record| record.model.insert_all!(rows[record.type]) if rows[record.type].any? }
      end

      # The home the profile names is the home there is, whatever the file's
      # zone periods said (SPEC §3.1), and a file with none has a first one now.
      ZonePeriod.follow_home!(@user.timezone)
      restore_the_photo(photo)
      @user.touch
      Current.zones = nil
    end

    def read_what_was_written
      rows = AUTHORED.to_h { [ it.type, [] ] }
      profile = photo = nil
      types = RECORDS.reject(&:machine?).map(&:type)

      Reader.new(@source).each_line(only: types) do |_, line|
        record = BY_TYPE[line["t"]]
        next if record.nil? || record.machine?

        attributes = record.coerce(line, now: @now)
        case record.mode
        when :fields then profile = attributes
        when :attachment then photo = attributes
        else rows[record.type] << attributes
        end
      end
      [ rows, profile, photo ]
    end

    # The file's photo replaces the account's, and a file with none leaves none:
    # what the person had when it was made is what they get.
    #
    # A photo that is already the file's is left alone, so that running the same
    # restore again does not make a second copy of it.
    def restore_the_photo(photo)
      if photo
        bytes = photo[:data].unpack1("m0")
        return if @user.avatar.attached? && @user.avatar.blob.checksum == Digest::MD5.base64digest(bytes)

        @user.avatar.attach(io: StringIO.new(bytes), filename: photo[:filename], content_type: photo[:content_type])
        raise Failed, "photo" unless @user.avatar.attached?
      elsif @user.avatar.attached?
        @user.avatar.purge
      end
    end

    # ---- what the machine wrote ------------------------------------------

    def write_what_was_logged
      zones = Zones::Timeline.for(@user)
      current = nil
      rows = []

      Reader.new(@source).each_line(only: MACHINE.map(&:type)) do |_, line|
        record = BY_TYPE[line["t"]]
        next if record.nil? || !record.machine?

        if current && (record != current || rows.length >= @batch)
          flush(current, rows)
        end
        current = record

        attributes = record.coerce(line, now: @now)
        attributes[:day] = zones.day_of(attributes[record.cursor[1]]) if record.cursor.first == :day
        rows << attributes
      end
      flush(current, rows) if current
    end

    # One chunk, one transaction, inserted where it is not already there: the
    # unique index on `source_uid` is what makes a row that arrived first win,
    # and what makes writing the same chunk twice write it once.
    def flush(record, rows)
      return if rows.empty?

      raise Gone if Account.gone?(@user)

      inserted = retrying do
        ActiveRecord::Base.transaction { record.model.insert_all(rows, unique_by: :source_uid).length }
      end
      @inserted[record.type] += inserted
      @skipped[record.type] += rows.length - inserted
      rows.each { @days << it[:day] if it[:day] }
      @done += rows.length
      rows.clear
      publish(state: "running", phase: "filing", done: @done, total: @total)
    end

    # A busy database is a moment, not a failure: an AID's upload holds the
    # write lock for a few milliseconds, and the connection already waits five
    # seconds for it. Past that, a few more tries with a little room.
    def retrying
      attempts = 0
      begin
        yield
      rescue ActiveRecord::StatementTimeout
        raise if (attempts += 1) >= RETRIES

        sleep(attempts)
        retry
      end
    end

    # ---- afterwards ------------------------------------------------------

    # Rows that were already there were filed under the timeline the account
    # had before the file's zones arrived. If that is not the timeline now,
    # they are filed again. `Refile` also rebuilds the totals of every day it
    # reaches, so those days are not done twice.
    def refile_what_was_there
      @refiled = Set.new
      zones = Zones::Timeline.for(@user)
      return if @reach.nil? || filing_of(zones) == @filed_under

      from, to = @reach.map { it.in_time_zone("UTC") }
      @refiled = Zones::Refile.new(from - 2.days, to + 3.days, user: @user, zones: zones).run
      raise Gone if Account.gone?(@user)
    end

    # The day totals of every day a restored row landed on, and of every day
    # whose totals were made for another target range: the profile may have
    # changed it, and a screen reads a day's totals, never its readings.
    def recompute_the_totals
      zones = Zones::Timeline.for(@user)
      days = (@days.to_a + DayStat.stale_for(@user.low_mgdl, @user.high_mgdl).pluck(:day)).uniq - @refiled.to_a
      days.sort!

      days.each_with_index do |day, index|
        raise Gone if Account.gone?(@user)

        DayStat.recompute(day, user: @user, zones: zones)
        publish(state: "running", phase: "totals", done: index + 1, total: days.length) if (index % 25).zero?
      end
    end

    # A Sidecar account has a Nightscout that still holds what happened after
    # the file was made, so the walk is sent back to the file's last reading.
    # Default mode cannot fill the gap: an AID uploads new data only (T17).
    def catch_up
      return unless @user.sidecar? && @user.nightscout_connection

      last = @summary.last_reading_at
      days = last ? ((Time.current - last) / 1.day).ceil + 2 : Nightscout::Backfill::TARGET_DAYS
      BackfillJob.perform_later(target_days: days.clamp(1, Nightscout::Backfill::EVERYTHING))
    end
  end
end
