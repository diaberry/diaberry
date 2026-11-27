# What Profile says about the nightly backup, in two places that must agree: the
# line in About and the card above everything (SPEC §8.8). Both read the one
# `Backup::Status`, once per page.
module BackupHelper
  # Whether an updater reports to this copy is the gate: only an install the
  # installer made has the `diaberry-backup` command the words point at.
  def backup_status
    @backup_status ||= Backup::Status.read(updater: Updater::Status.read.updater?)
  end

  def backup_notice
    @backup_notice ||= Backup::Notice.from_cookie(cookies.signed[:backup_notice], backup_status)
  end
end
