# The Close on the backup card at the top of Profile (SPEC §8.8). One action,
# and all it does is move the cookie a week on and send you back where you were:
# the install banner's X (SPEC §7.5), except that this one always comes back.
# The offer of a post-quantum key sends `kind=key`, and waits on its own date, so
# that closing it never silences a warning about backups that have stopped.
class BackupNoticeController < ApplicationController
  def destroy
    notice = Backup::Notice.from_cookie(cookies.signed[:backup_notice]).dismissed(kind: params[:kind])

    cookies.signed.permanent[:backup_notice] = {
      value: notice.to_cookie, httponly: true, same_site: :lax,
      secure: request.ssl?
    }

    redirect_back fallback_location: profile_path
  end
end
