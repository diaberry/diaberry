module Account
  # The copies of the database that sit on the same volume, and that an erase
  # has to take with it (SPEC §6.5, §13.3): a delete that leaves a full copy of
  # every reading behind is not one.
  #
  # - `docker/hooks/pre-backup` writes `storage/snapshots/<name>.sqlite3` for
  #   every database, so a host that copies the volume gets a file that opens.
  # - `bin/backup` writes `diaberry-YYYY-MM-DD.tar.age` (and `.tar`, when
  #   plaintext was asked for) into `BACKUP_DIR`, or `storage/backups`.
  # - `bin/restore` does not overwrite the diary it replaces: it moves it aside
  #   as `production.sqlite3.before-restore-<seconds>`, in `storage/` beside
  #   the live database, and says so when it finishes. It is a whole diary, and
  #   nothing else removes it.
  # - On a host with no terminal the public key the nightly backups are locked
  #   to is a one-line file, `storage/backup_recipient` (`Backup::Recipient`).
  #   It opens nothing, but a reset is a fresh install and must not keep the
  #   old padlock: the next person to set up makes their own.
  #
  # Found by name in those directories and nowhere else: regular files
  # only, no recursion, and nothing reached through a symlink. What a person
  # copied off the server is theirs to delete, and the backups guide says so.
  class Copies
    SNAPSHOTS = %w[*.sqlite3].freeze
    ARCHIVES = %w[diaberry-*.tar.age diaberry-*.tar].freeze
    # Never `*.sqlite3` here: that is the live database's own name, which an
    # erase empties and leaves in place. The number after the dash is what
    # `date +%s` gave `bin/restore`.
    BEFORE_RESTORE = %w[*.sqlite3.before-restore-[0-9]*].freeze

    class << self
      # These three are where the paths come from, so a test can point them at
      # a temporary directory. The test environment does it for every test
      # (`config/environments/test.rb`): its databases live in the same
      # `storage/` as a developer's own backups, and a suite that erased the
      # account would otherwise delete them.
      def snapshots_dir
        Rails.configuration.x.copies.snapshots_dir || Rails.root.join("storage", "snapshots")
      end

      def backups_dir
        Rails.configuration.x.copies.backups_dir ||
          Rails.root.join(ENV["BACKUP_DIR"].presence || "storage/backups")
      end

      # The directory the live database is in, which is where `bin/restore`
      # puts the one it replaced (`${storage}/production.sqlite3`).
      def database_dir
        Rails.configuration.x.copies.database_dir || Rails.root.join("storage")
      end

      # The one-line file holding the public key of a host with no terminal.
      def recipient_path
        Rails.configuration.x.copies.recipient_path || Rails.root.join("storage", "backup_recipient")
      end

      # The backup archives in a directory (the nightly ones, `.tar.age`, and a
      # plaintext `.tar`), as paths. The erase removes them and Profile → About
      # reads their dates (`Backup::Status`, SPEC §8.8 item 7), so what counts as
      # an archive is decided here once. Only names are matched and only names
      # and times should be read from what comes back, never the contents.
      def archives(directory = backups_dir) = matching(Pathname(directory), ARCHIVES)

      # Regular files whose names match, in one directory: no recursion and
      # nothing reached through a symlink. A directory that is not there is
      # simply empty.
      def matching(directory, patterns)
        return [] unless directory.directory?

        patterns.flat_map { directory.glob(it) }.uniq.select { !File.symlink?(it) && File.file?(it) }
      end
    end

    def initialize(snapshots: self.class.snapshots_dir, backups: self.class.backups_dir, database: self.class.database_dir,
                   recipient: self.class.recipient_path)
      @recipient = Pathname(recipient)
      @places = {
        snapshots: [ Pathname(snapshots), SNAPSHOTS ],
        backups: [ Pathname(backups), ARCHIVES ],
        storage: [ Pathname(database), BEFORE_RESTORE ]
      }
    end

    # Deletes what it finds and returns what it could not, as short labels
    # ("backups/diaberry-2026-09-30.tar.age", or
    # "storage/production.sqlite3.before-restore-1765123456") for the notice to
    # say. A copy that will not go is reported and never raised: the rest of
    # the erase is done and the person has to be told, not shown an error page
    # over a half-empty diary.
    def remove
      from_places = @places.flat_map do |name, (directory, patterns)|
        next [ "#{name}/" ] if File.symlink?(directory)

        files(directory, patterns).filter_map { "#{name}/#{it.basename}" unless delete(it) }
      end
      from_places + remove_recipient
    end

    private

    # The padlock of a host with no terminal. A regular file by its own name and
    # nothing reached through a symlink, like everything else here.
    def remove_recipient
      return [] if File.symlink?(@recipient) || !File.file?(@recipient)

      delete(@recipient) ? [] : [ "storage/#{@recipient.basename}" ]
    end

    def files(directory, patterns) = self.class.matching(directory, patterns)

    # The file's name and the kind of failure, never anything about what was in
    # it (SPEC §6.4).
    def delete(file)
      File.delete(file)
      true
    rescue SystemCallError => e
      Rails.logger.warn("Copy not removed: #{file.basename} (#{e.class})")
      false
    end
  end
end
