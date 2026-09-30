# Taking a backup into the account that is signed in (SPEC §8.8 item 6b, §8.12.5).
#
# It replaces what the person wrote, so it has Delete's gravity and the same two
# proofs: a word typed out, and a passkey asked for with the request (SPEC
# §6.1). **The file is read before either is asked for.** A backup that cannot
# be used is refused where it was chosen, in words, and costs no tap: the
# passkey is for a file that is known to be whole (B18).
#
# Four states of one address, read from what the session holds and what the
# restore says, so that leaving the page and coming back finds it where it was:
# nothing chosen (back to the profile), a file chosen and checked (the receipt
# and the two proofs), a restore running (how far it has got), and a restore
# over (done, or stopped with the reason).
class BerryImportController < ApplicationController
  include FreshPasskey

  CONFIRMATION = "REPLACE".freeze
  STAGED = :berry_import

  # The same ceiling the wizard's upload has, for the same reason: the file is
  # read end to end before it is kept.
  rate_limit to: 6, within: 1.minute, name: "backup", only: :create,
             with: -> { redirect_to profile_path(anchor: "import"), flash: { import_error: I18n.t("berry.import.too_many") } }

  before_action :require_staged_file, only: %i[update retry]
  before_action :require_fresh_passkey, only: :update

  def show
    @restore = Berry::Restore.progress
    @staged = staged
    return redirect_to(profile_path(anchor: "import")) if @staged.nil? && !Berry::Restore.running?

    @view = view_for(@restore)
    forget_the_file if @view == :done
  end

  # The polled frame on the progress view.
  def progress
    @restore = Berry::Restore.progress
    @view = view_for(@restore)
    forget_the_file if @view == :done

    render partial: "berry_import/progress", locals: { restore: @restore, view: @view }
  end

  # A file chosen. It is read here, before anything is kept or anyone is asked
  # for a passkey; one that is refused never lands on the disk, and leaves an
  # earlier choice where it was.
  def create
    return redirect_to(berry_import_path) if Berry::Restore.running?

    file = params.dig(:berry_import, :file)
    raise Berry::Refused.new(:not_a_berry) unless file.respond_to?(:tempfile)

    summary = Berry::Check.call(file.tempfile)
    discard_staged_blob
    file.tempfile.rewind
    blob = ActiveStorage::Blob.create_and_upload!(io: file.tempfile, filename: "diaberry.berry",
                                                  content_type: "application/octet-stream", identify: false)
    session[STAGED] = { "blob" => blob.signed_id, "summary" => summary.to_h, "asked" => false }
    redirect_to berry_import_path
  rescue Berry::Refused => refused
    Rails.logger.info("Backup refused from the profile: #{refused.where}")
    redirect_to profile_path(anchor: "import"), flash: { import_error: refused.message }
  end

  # The go-ahead: the passkey has been checked (`require_fresh_passkey`), and the
  # word is what is left. Everything the person wrote is replaced from here.
  def update
    return refuse(I18n.t("berry.import.type_the_word", word: CONFIRMATION)) unless params[:confirm].to_s.strip == CONFIRMATION
    return redirect_to(berry_import_path) if Berry::Restore.running?

    blob = staged_blob or return gone
    session[STAGED] = session[STAGED].merge("asked" => true)
    Berry::Restore.enqueue(blob)
    redirect_to berry_import_path
  end

  # "Try again", for a restore that stopped. Already agreed to, with the word and
  # the passkey, so it asks for neither again: it runs the same file the same way,
  # and what it wrote is replaced and what it added is skipped where it is there.
  # **Only for a file that was agreed to.** Without that, this address would start
  # a restore of a file that was merely chosen, and the two proofs would be
  # something a person could step around.
  def retry
    return redirect_to(berry_import_path) unless staged["asked"]

    blob = staged_blob or return gone
    Berry::Restore.enqueue(blob) unless Berry::Restore.running?
    redirect_to berry_import_path
  end

  # Changing one's mind, before or after a failure.
  def destroy
    discard_staged_blob
    session.delete(STAGED)
    redirect_to profile_path(anchor: "import")
  end

  private

  # Said inside the confirmation, which is the page that was asked to go ahead:
  # the word was wrong, or the passkey was refused (SPEC §8.8 item 9's idiom).
  def refuse_without_passkey = refuse(passkey_refusal)

  def refuse(message)
    redirect_to berry_import_path, flash: { import_error: message }
  end

  def gone
    session.delete(STAGED)
    redirect_to profile_path(anchor: "import"), flash: { import_error: I18n.t("berry.import.gone") }
  end

  def require_staged_file
    redirect_to profile_path(anchor: "import") if staged.nil?
  end

  def staged = session[STAGED].presence

  def staged_blob
    return nil if staged.nil?
    ActiveStorage::Blob.find_signed(staged["blob"])
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    nil
  end

  def discard_staged_blob = staged_blob&.purge_later

  # A restore that is over has nothing more to hold on to: the job purged the
  # file when it finished, and the session only needs to stop pointing at it.
  def forget_the_file = session.delete(STAGED)

  # What the address shows. A file that has been chosen and not yet agreed to
  # is the receipt, unless a restore is already running (started from elsewhere),
  # which is what there is to say. After that it is the restore's: running, over,
  # or stopped. A restore that has gone quiet, or left nothing to report, is told
  # as stopped, with the same way on: the file is still there to run again.
  def view_for(restore)
    running = Berry::Restore.running?
    return :confirm if staged && !staged["asked"] && !running
    return :progress if running

    restore && restore[:state] == "done" ? :done : :failed
  end

  # The summary the receipt shows, from what `create` kept.
  def staged_summary = (Berry::Summary.from_h(staged["summary"]) if staged)
  helper_method :staged, :staged_summary
end
