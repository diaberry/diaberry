# The screen that makes the nightly backup's key on a host with no terminal and
# shows its private half once (SPEC §13.3). The installer's wrapper does this at
# a terminal; a host that is only an image and a volume has none, so the browser
# is the one place a person can be handed it.
#
# **The private key is in the page and nowhere else.** A GET makes a fresh pair
# and prints it; the server keeps nothing. The public half rides in a hidden
# field, signed, so that "I saved it" can only keep the padlock this page made
# (a forged or old one is refused, and the person is shown a new key, which they
# can see is new). Nothing is kept until they press it, exactly as the wrapper
# keeps nothing until Enter: a reload, a closed tab or a lost connection leaves
# no key and no half-state, and the next visit makes another.
#
# Once a key is kept the screen is gone. There is no way back to see it again
# and none to replace it: a padlock swapped for another one would make every
# later backup readable by whoever swapped it (`Backup::Recipient`).
#
# 404 anywhere but a host with no terminal (`Backup::Hosted`): the installer's
# installs make their key at a terminal, and never have this screen.
class BackupKeyController < ApplicationController
  # The wizard's bare page: no header and no install banner on the one screen a
  # person must not be distracted from.
  layout "plain"

  # The app's usual "revalidate" is a caching directive from the controller, and
  # Rails lets any such directive override a no-store set by hand. A copy of this
  # page in a browser's disk cache would be a copy of the key, so this screen
  # sets its own.
  skip_before_action :never_store_health_data
  before_action :require_hosted
  before_action :leave_when_kept

  def show
    response.headers["Cache-Control"] = "no-store"
    @first = first?
    @continue_path = continue_path
    @pair = Backup::Recipient.generate
    @token = verifier.generate(@pair.public_key, purpose: :backup_key, expires_in: 1.hour)
  rescue Backup::Recipient::Unavailable
    Rails.logger.warn("Backup key: age-keygen could not make a post-quantum pair")
    @pair = nil
  end

  def create
    public_key = verifier.verified(params[:public_key].to_s, purpose: :backup_key)
    return redirect_to(backup_key_path(first: params[:first].presence), alert: STALE) if public_key.nil?

    Backup::Recipient.keep!(public_key)
    # The first backup now, so the install ends with proof and not a promise.
    NightlyBackupJob.perform_later
    redirect_to continue_path, notice: (DONE unless first?)
  rescue Backup::Recipient::Kept
    redirect_to continue_path
  end

  private

  STALE = "That page was too old, so this is a new key. Save this one.".freeze
  DONE = "Nightly backups are on. The first one is being made now.".freeze

  def require_hosted
    head :not_found unless Backup::Hosted.on?
  end

  def leave_when_kept
    redirect_to continue_path if Backup::Recipient.kept?
  end

  # `first` is the wizard's hand-over: the person has just made their passkey,
  # and the setup screen is next. Anywhere else the way on is the profile.
  def first? = params[:first].present?

  def continue_path = first? ? onboarding_path(step: "setup") : profile_path

  def verifier = Rails.application.message_verifier(:backup_key)
end
