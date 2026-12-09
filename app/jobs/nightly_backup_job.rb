require "open3"

# The nightly backup on a host that has no terminal and no timer (SPEC §13.3):
# the same `bin/backup`, locked to the public key the person was given the
# other half of, run by the app's own schedule instead of the host's.
#
# It does nothing anywhere else. An install the installer made has its own
# timer and its own key in its env file, and a second, silent archive from the
# app would be a copy nobody asked for. It does nothing either until a key has
# been kept (`Backup::Recipient`): writing the diary out unlocked is the one
# thing a backup must not do, and `bin/backup` refuses it as well.
#
# **A full disk must never break the diary.** Before it copies anything it asks
# how much room the volume has, and skips the night, saying so in the log, when
# that is not twice what it would copy. A skipped night is not an error: the
# card on Profile says so after three of them (`Backup::Status`).
#
# The script gets a PATH, the key, and where to write, and nothing else: no
# secret key base, no credential. What it prints is logged, and it prints
# paths and sizes; the key is the public half, and the private half was never
# here.
class NightlyBackupJob < ApplicationJob
  queue_as :low

  # How much room the volume needs, as a multiple of what is copied: the copy
  # itself and the diary's own growth until the next night.
  ROOM_FACTOR = 2

  # `bin/backup` ended badly. Raised so Solid Queue keeps the failure and the
  # job is tried again (ApplicationJob), with the script's words in the message.
  Failed = Class.new(StandardError)

  class << self
    def script = Rails.root.join("bin/backup")

    def database_path
      Rails.root.join(ActiveRecord::Base.connection_db_config.database.to_s)
    end

    # What `bin/backup` copies: the database with its log files beside it, and
    # the uploaded files.
    def bytes_to_copy
      database = Dir.glob("#{database_path}*").sum { File.size?(it).to_i }
      files = Dir.glob(Rails.root.join("storage", "files", "**", "*")).sum { File.file?(it) ? File.size(it) : 0 }
      database + files
    end

    # Free bytes on the volume, or nil when it cannot be told: a check that
    # cannot run does not stop a backup.
    def free_bytes(directory)
      out, status = Open3.capture2("df", "-Pk", directory.to_s, err: File::NULL)
      return unless status.success?

      available = out.lines.last.to_s.split[3]
      available.to_i * 1024 if available&.match?(/\A\d+\z/)
    rescue SystemCallError
      nil
    end

    def run(public_key)
      env = { "PATH" => ENV.fetch("PATH", ""),
              "BACKUP_PUBKEY" => public_key,
              "BACKUP_DIR" => Account::Copies.backups_dir.to_s,
              "DATABASE_PATH" => database_path.to_s }
      env["BACKUP_KEEP_DAYS"] = ENV["BACKUP_KEEP_DAYS"] if ENV["BACKUP_KEEP_DAYS"].present?
      Open3.capture2e(env, script.to_s, unsetenv_others: true)
    end
  end

  def perform
    return unless Backup::Hosted.on?

    public_key = Backup::Recipient.read or return
    return unless room?

    output, status = self.class.run(public_key)
    raise Failed, "bin/backup failed: #{output.to_s.strip.last(400)}" unless status.success?

    Rails.logger.info("Nightly backup: #{output.to_s.lines.last.to_s.strip}")
  end

  private

  def room?
    free = self.class.free_bytes(Account::Copies.database_dir)
    return true if free.nil?
    return true if free >= ROOM_FACTOR * self.class.bytes_to_copy

    Rails.logger.warn("Nightly backup skipped: not enough room on the disk for a copy")
    false
  end
end
