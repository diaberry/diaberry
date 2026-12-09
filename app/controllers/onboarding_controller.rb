class OnboardingController < ApplicationController
  include WebauthnCeremony

  layout "plain"

  allow_without_account

  # Outermost: a stranger on a gated deployment learns nothing about whether
  # there is an account here to find.
  before_action :require_setup_authorization
  before_action :refuse_once_an_account_exists
  # After both of those, so a stranger still learns nothing from it.
  before_action :ask_for_a_computer
  before_action :load_state

  # Only the upload is worth limiting. It writes a blob to disk before any
  # account exists, and a small VPS has little disk to spare (SPEC §6.5) — but
  # nudging a target range is forty taps of a button, not an attack, so the
  # rest of the wizard is left alone.
  rate_limit to: 10, within: 1.minute,
             if: -> { params.dig(:onboarding, :photo).present? },
             with: -> { head :too_many_requests }

  # A backup is read end to end before it is kept, so it is the dearer upload,
  # and it has a bucket of its own: choosing a photo must not use up its tries.
  # Typing its password is the same cost again, and counts against the same six.
  rate_limit to: 6, within: 1.minute, name: "backup",
             if: -> { params.dig(:onboarding, :berry).present? || params.dig(:onboarding, :berry_password).present? },
             with: -> { head :too_many_requests }

  def show
    @step = requested_step
    # Where the ring travels from, and nothing to travel when the step has not
    # changed: `previous_step` alone made the ring replay its journey on every
    # render of a step, so pressing something that answers in place — "Set it
    # up from another device", a greyed app — walked the ring backwards and
    # filled it again for nothing (a user report).
    @arrived_from = session[:onboarding_drawn]
    session[:onboarding_drawn] = @step
    mint_upload_credential if @step == "connect" && @state.default_mode?
    return unless @step == "setup"

    @outcome = Onboarding::SetupOutcome.for(Current.user, started_at: setup_started_at, can_retry: restore_blob.present?)
    @grid = Onboarding::SetupGrid.new(user: Current.user, outcome: @outcome)
  end

  # The frame on the connect step. Says the same thing until an upload lands,
  # and then says so - which is the only news this screen can give.
  def first_reading
    render partial: "onboarding/first_reading",
           locals: { arrived: UploadCredential.first&.last_upload_at.present? }
  end

  # The frame on the setup screen, polled every three seconds.
  def setup_progress
    outcome = Onboarding::SetupOutcome.for(Current.user, started_at: setup_started_at, can_retry: restore_blob.present?)
    finish_setup! if outcome.enter?

    render partial: "onboarding/setup_progress",
           locals: { outcome: outcome, grid: Onboarding::SetupGrid.new(user: Current.user, outcome: outcome) }
  end

  # "Enter Diaberry", "Set this up later", "Go in without history".
  def enter
    Current.user.nightscout_connection&.destroy if params[:without_history].present?
    finish_setup!
    redirect_to root_path
  end

  # "I turned it on": the ten minutes start again from here, so the screen
  # gives the phone another fair go rather than staying stuck on its verdict.
  def recheck
    session[:setup_restarted_at] = Time.current.iso8601
    redirect_to onboarding_path(step: "setup")
  end

  # "Try again", from a setup screen whose restore did not finish. The staged
  # file is still where it was left, and what the restore wrote is replaced and
  # what it added is skipped where it is there, so running it again is safe.
  def restore_again
    blob = restore_blob
    Berry::Restore.enqueue(blob) if blob
    redirect_to onboarding_path(step: "setup")
  end

  # "Give me a new password", from a setup screen that has watched the door
  # turn the app's password down. The setup is over - the profile is where the
  # new one is shown and the only place it can be - so this hands over and
  # goes there with it (SPEC §8.1).
  def new_password
    credential = UploadCredential.first
    password = credential ? credential.rotate! : UploadCredential.mint!(claimed: true).last
    finish_setup!
    redirect_to profile_path(manage: 1), flash: { upload_password: password }
  end

  def update
    @step = requested_step

    # Starting over from the beginning throws away the credential the wizard
    # minted and everything it let in. Before an account exists nothing else
    # could have written those rows (SPEC §3.13).
    Beacon::PendingCredential.discard! if @step == "welcome"
    # Nor does it keep a backup chosen earlier: the big button is the path
    # without one, and the link beside it is the way back to the path with.
    # Asked of the address and not of `@step`, which falls back to the welcome
    # for any step it does not know, and the Create button posts to one
    # (`step=done`): it is not starting over.
    @state.forget_berry! if params[:step] == "welcome" && (@state.berry_staged? || @state.berry_locked?)

    case params[:action_name]
    when "back"     then redirect_to_step(@state.previous_step(@step))
    when "skip"     then skip_step
    when "create"   then create_account
    when "stay"     then apply_and_stay
    when "pick_aid" then ask_which_app_again
    else advance
    end
  end

  private

  # "Connect AID straight to Diaberry instead", on the Nightscout step. It asks
  # the question again rather than switching mode where it stands: one screen
  # to follow instead of a mode that changed under you (user report: "its fine to
  # generically push the user to Which AID app do you use right now? ... the
  # remembering cookie thing is just mess and hit and miss").
  #
  # The Nightscout answers go with it. They belong to a path no longer being
  # taken, and one left behind is not merely untidy: `Completion` builds a
  # connection from a URL alone, so an abandoned address would follow someone
  # into an account they meant to point their AID at.
  def ask_which_app_again
    @state.source_mode = nil
    NIGHTSCOUT_ANSWERS.each { @state.public_send(:"#{it}=", nil) }
    @state.save(session)
    redirect_to_step("aid")
  end

  # Derived, so a new `nightscout_*` answer is cleared by this without anybody
  # having to remember to add it. The history range goes with them: it was an
  # answer about that Nightscout.
  NIGHTSCOUT_ANSWERS = (Onboarding::State::ATTRIBUTES.grep(/\Anightscout_/) + [ :import_range ]).freeze

  def setup_started_at
    restarted = session[:setup_restarted_at]
    (restarted && Time.zone.parse(restarted)) || Current.user.created_at
  end

  def finish_setup!
    Current.user.update!(setup_finished_at: Time.current) if Current.user&.setup_finished_at.nil?
    session.delete(:setup_restarted_at)
  end

  MISSING = {
    "berry" => "Choose your backup file first.",
    "name" => "A name, so your reports have one on them.",
    "connect" => "Paste the address of your Nightscout site.",
    "treatment" => "Pick the one that describes you.",
    "nsq" => "Yes or no, whichever it is.",
    "import" => "Pick how much to bring over."
  }.freeze

  def requested_step
    step = params[:step].presence_in(Onboarding::State::STEPS) || "welcome"
    # You cannot skip ahead to the passkey before there is anything to sign.
    return "name" if step == "account" && !@state.ready_to_create?
    # The setup screen belongs to the first session, not to the wizard: without
    # an account there is nothing for it to report on.
    return "welcome" if step == "setup" && Current.user.nil?

    step
  end

  def advance
    ok = apply_step
    # Sidecar's connect step and the history import both hand over credentials
    # we have to try before moving on, so a wrong one is answered here rather
    # than by a silent job later. Applied first, or there would be nothing to
    # probe with.
    return connect_nightscout if ok && probes_nightscout?

    unless ok && @state.complete?(@step)
      # Otherwise Continue looks broken rather than refused.
      flash.now[:alert] ||= missing_message
      return render :show, status: :unprocessable_entity
    end
    redirect_to_step(@state.next_step(@step))
  end

  # The import step is refused for two different reasons, and the second one
  # is not "pick how much": a range is picked, and the fields under it are
  # empty. "Pick how much to bring over" on a lit chip would be the screen
  # arguing with itself.
  def missing_message
    if @step == "import" && @state.import_range.present?
      "Paste the address and password of your Nightscout site."
    else
      MISSING.fetch(@step, "This one is needed before moving on.")
    end
  end

  # A refused field (a bad date, a rejected photo) renders in place — its
  # flash.now would not survive the redirect.
  def apply_and_stay
    if apply_step
      redirect_to_step(@step)
    else
      render :show, status: :unprocessable_entity
    end
  end

  # Skipping a step forgets whatever half-answer it holds.
  def skip_step
    case @step
    when "photo" then forget_photo
    when "dob"   then @state.dob_day = @state.dob_month = @state.dob_year = nil
    when "diagnosed" then @state.dx_day = @state.dx_month = @state.dx_year = nil
    end
    @state.save(session)
    redirect_to_step(@state.next_step(@step))
  end

  # Only what this request actually sent is applied: the choice-card steps post
  # a single button value, and Continue posts the form without it.
  def apply_step
    ok =
      case @step
      when "berry"      then attach_berry
      when "name"       then apply_name
      when "photo"      then attach_photo
      when "treatment"  then apply_choice(:treatment, %w[aid mdi])
      when "aid"        then apply_aid
      when "connect"    then apply_connect
      when "nsq"        then apply_choice(:ns_used, %w[yes no])
      when "import"     then apply_import
      when "dob"        then apply_dob
      when "diagnosed"  then apply_diagnosed
      when "units"      then apply_units
      when "target"     then apply_target
      when "nightscout" then apply_nightscout_fields
      else true
      end
    @state.timezone = field(:timezone).presence || @state.timezone
    @state.save(session)
    ok
  end

  def apply_choice(attribute, allowed)
    key = attribute.to_sym
    @state.public_send(:"#{key}=", field(key).presence_in(allowed)) if params[:onboarding]&.key?(key)
    true
  end

  # Picking an app puts you in Default mode, unless the app is on
  # `Onboarding::UNSUPPORTED_APPS`, in which case it is remembered but moves
  # nobody on (§8.1 item 5). The same list the card greys itself from: greying
  # the card and still putting the person in Default mode would be a screen
  # that says one thing and does another.
  def apply_aid
    if params[:onboarding]&.key?(:aid_app)
      @state.aid_app = field(:aid_app).presence_in(User::AID_APPS)
      @state.source_mode =
        Onboarding::UNSUPPORTED_APPS.include?(@state.aid_app) ? nil : "default"
    end
    @state.source_mode = "sidecar" if field(:source_mode) == "sidecar"
    drop_pending_credential unless @state.default_mode?
    true
  end

  # Sidecar's connect step carries the history chips as well as the address:
  # its Nightscout is the source, so "how far back" is asked where the source
  # is named rather than on a step of its own (SPEC §8.1 item 6). No "none"
  # here — a Nightscout we will read every five minutes is not one to start
  # fresh from.
  def apply_connect
    @state.source_mode = field(:source_mode) if field(:source_mode).presence_in(User::SOURCE_MODES)
    drop_pending_credential unless @state.default_mode?
    if params[:onboarding]&.key?(:import_range)
      @state.import_range = field(:import_range).presence_in(Onboarding::State::SIDECAR_RANGES)
    end
    apply_nightscout_fields
  end

  def apply_import
    @state.import_range = field(:import_range).presence_in(Onboarding::State::IMPORT_RANGES) if params[:onboarding]&.key?(:import_range)
    apply_nightscout_fields
  end

  def probes_nightscout?
    return false unless @state.nightscout_credentials?

    (@step == "connect" && !@state.default_mode?) ||
      (@step == "import" && @state.import_range.present? && @state.import_range != "none")
  end

  # Going Sidecar takes the wizard's credential with it, and the rows it let
  # in: a pending row outliving the path that minted it was a password the
  # door refused for ever once the account existed (SPEC §3.13). Before an
  # account exists nothing else could have written those rows. The plaintext
  # goes too, so coming back to Default mints afresh.
  def drop_pending_credential
    Beacon::PendingCredential.discard!
    @state.upload_credential_id = nil
    session.delete(:upload_password)
  end

  # One pending credential per wizard session. The plaintext lives only in this
  # session: a wizard that is abandoned takes it with it (SPEC §3.13).
  #
  # Unless the phone already has it. A credential the door has accepted an
  # upload with is in somebody's Trio, and a second browser opening this step -
  # the laptop after the phone, a private window - used to mint a new one and
  # destroy that one, so the app that had just said *connected* was refused
  # from then on. That row is kept and shown as what it is: already in use.
  def mint_upload_credential
    existing = UploadCredential.find_by(id: @state.upload_credential_id)
    if existing.nil? || session[:upload_password].blank?
      in_use = Beacon::PendingCredential.row
      if in_use&.last_upload_at.present?
        @state.upload_credential_id = in_use.id
        @state.save(session)
        session.delete(:upload_password)
      else
        credential, password = UploadCredential.mint!(claimed: false)
        @state.upload_credential_id = credential.id
        @state.save(session)
        session[:upload_password] = password
      end
    end

    # The other-device panel hands over the plaintext, so there is none to
    # hand over for a credential this session never saw.
    return unless params[:self].present? && session[:upload_password].present?

    # Only once the panel has been asked for. It used to be minted on every
    # view of the step, which is what kept the panel permanently open: the
    # view showed it whenever a link existed, so "Set it up from another
    # device" was never drawn and there was nothing to press (§8.1 item 6).
    link = RevealLink.where(kind: "upload_setup").unrevealed.where(expires_at: Time.current..).first
    link ||= RevealLink.mint!(kind: "upload_setup", secret: session[:upload_password],
                              app_label: @state.aid_label).first
    @setup_link = link.url
  end

  def apply_name
    @state.name = field(:name).to_s.strip if params[:onboarding]&.key?(:name)
    true
  end

  def field(name) = params.dig(:onboarding, name)

  # This route is reachable before any account exists, so a bad upload must be
  # refused BEFORE the blob is written to disk — the model validation on User
  # only runs at account creation, after the bytes have already landed.
  # Without the size gate, the open setup window is a way to fill a small
  # VPS's disk.
  def attach_photo
    file = field(:photo)
    return true if file.blank?
    unless file.respond_to?(:open) && Avatar.acceptable_type?(file.content_type)
      return refuse_photo("That does not look like a photo. A JPG or PNG works.")
    end
    if file.size > Avatar::MAX_UPLOAD_BYTES
      return refuse_photo("That photo is larger than " \
                          "#{Avatar::MAX_UPLOAD_BYTES / 1.megabyte} MB. A smaller one, please.")
    end

    # A second upload replaces the first rather than stacking up behind the
    # nightly sweep of unattached blobs.
    forget_photo

    # Only the downscale is kept. What a phone hands over is megapixels the app
    # has no use for, and this runs before any account exists, where the disk is
    # least defended (SPEC §6.5).
    small = Avatar.downscale(file.open)
    blob =
      if small
        ActiveStorage::Blob.create_and_upload!(io: small, filename: "avatar.jpg",
                                               content_type: "image/jpeg")
      else
        ActiveStorage::Blob.create_and_upload!(io: file.open, filename: file.original_filename,
                                               content_type: file.content_type)
      end
    @state.photo_signed_id = blob.signed_id
    true
  end

  def forget_photo
    @state.photo&.purge_later
    @state.photo_signed_id = nil
  end

  def refuse_photo(message)
    flash.now[:alert] = message
    false
  end

  # A backup chosen on the welcome screen's link (SPEC §8.12.5). It is read end
  # to end *before* it is kept, so a file that is refused never lands on the
  # disk as a blob, and what is kept is known to be whole. The reasons are the
  # check's own sentences, which name a kind of record and a line and never
  # anything the file said. A second choice replaces the first; a refused one
  # leaves the first where it was.
  def attach_berry
    return open_berry if field(:berry_password).present?

    file = field(:berry)
    return true if file.blank?
    return refuse_photo(Berry::Refused.new(:not_a_berry).message) unless file.respond_to?(:tempfile)
    return keep_locked_berry(file.tempfile) if Berry::Lock.locked?(file.tempfile)

    summary = Berry::Check.call(file.tempfile)
    @state.berry_blob&.purge_later
    file.tempfile.rewind
    @state.stage_berry(keep_berry(file.tempfile), summary)
    true
  rescue Berry::Refused => refused
    Rails.logger.info("Backup refused at the wizard: #{refused.where}")
    refuse_photo(refused.message)
  end

  def keep_berry(io)
    ActiveStorage::Blob.create_and_upload!(io: io, filename: "diaberry.berry",
                                           content_type: "application/octet-stream", identify: false)
  end

  # A locked backup (SPEC §8.12.7) is kept as it came, which is safe to keep:
  # nobody can read it, and nothing of what it holds is known until its password
  # has been typed. The step then asks for it.
  def keep_locked_berry(tempfile)
    raise Berry::Refused.new(:too_large) if tempfile.size > Berry::Reader::MAX_UPLOAD_BYTES
    raise Berry::Refused.new(:unavailable) unless Berry::Lock.available?

    tempfile.rewind
    @state.stage_locked_berry(keep_berry(tempfile))
    true
  end

  # The password, typed. The file is opened and read end to end, as one that was
  # never locked is when it is chosen, and the plain copy is what the wizard
  # keeps from here on, so that creating the account and the restore after it
  # never need the password and nothing keeps it. A wrong password changes
  # nothing and is said on the step; any other refusal is the file's, and it
  # goes.
  def open_berry
    locked = @state.berry_locked_blob or return refuse_gone
    summary = opened = nil
    locked.open do |file|
      Berry::Lock.unlock(file, password: field(:berry_password).to_s) do |plain|
        summary = Berry::Check.call(plain)
        plain.rewind
        opened = keep_berry(plain)
      end
    end
    @state.stage_berry(opened, summary)
    true
  rescue Berry::Refused => refused
    Rails.logger.info("Locked backup refused at the wizard: #{refused.where}")
    @state.forget_berry! unless refused.reason == :wrong_password
    refuse_photo(refused.message)
  rescue ActiveStorage::FileNotFoundError
    refuse_gone
  end

  def refuse_gone
    @state.forget_berry!
    refuse_photo(I18n.t("berry.import.gone"))
  end

  def apply_dob
    return true unless params[:onboarding]&.key?(:dob_day)

    @state.dob_day = digits(field(:dob_day), 2)
    @state.dob_month = digits(field(:dob_month), 2)
    @state.dob_year = digits(field(:dob_year), 4)
    return true unless @state.date_of_birth_given?

    if @state.date_of_birth.nil?
      flash.now[:alert] = "That is not a date. Check the day, month and year."
      false
    elsif @state.date_of_birth > Date.current
      flash.now[:alert] = "That date is in the future."
      false
    else
      true
    end
  end

  def digits(value, length) = value.to_s.gsub(/\D/, "").first(length).presence

  # The same three fields as the date of birth, and the same refusals. Unlike
  # it, leaving them empty is allowed: plenty of people do not know the day.
  def apply_diagnosed
    return true unless params[:onboarding]&.key?(:dx_day)

    @state.dx_day = digits(field(:dx_day), 2)
    @state.dx_month = digits(field(:dx_month), 2)
    @state.dx_year = digits(field(:dx_year), 4)
    return true unless @state.diagnosed_given?

    if @state.diagnosed_on.nil?
      flash.now[:alert] = "That is not a date. Check the day, month and year."
      false
    elsif @state.diagnosed_on > Date.current
      flash.now[:alert] = "That date is in the future."
      false
    else
      true
    end
  end

  # Everything after this step re-renders in the chosen unit; the stored
  # numbers never move, because they are mg/dL underneath.
  #
  # The clock is stored on every answer, Continue included — whose form is
  # empty, so it stores whatever was showing pressed. Worked out again at the
  # end it could differ: the Create button posts the timezone a second time,
  # after this screen, and the guess would follow it (SPEC §8.1).
  def apply_units
    @state.units = field(:units).presence_in(Glucose::Units::ALL) || @state.units
    @state.clock = field(:clock).presence_in(Clock::ALL) || @state.clock_choice
    apply_home_zone
    true
  end

  # The time zone line on the same screen (SPEC §8.1): whatever it showed when
  # the screen was answered is home, and is stored now, because the Create
  # button posts the browser's zone again later and must not override a
  # choice. A name is kept only if it really names that zone.
  #
  # Continue always answers it — with the zone shown, when the form carried
  # none. A unit or a clock pressed while phone and Nightscout disagree does
  # not: its form leaves the question open on purpose.
  def apply_home_zone
    zone = @state.real_zone(field(:home_zone))
    zone ||= @state.real_zone(@state.zone_shown) unless params[:action_name] == "stay"
    return if zone.nil?

    @state.home_zone = zone
    @state.home_city = Zones::Places.city_for(zone, field(:home_city))
  end

  def apply_target
    case field(:bump)
    when "low_up"    then step_range(:low_mgdl, 1)
    when "low_down"  then step_range(:low_mgdl, -1)
    when "high_up"   then step_range(:high_mgdl, 1)
    when "high_down" then step_range(:high_mgdl, -1)
    when "reset"     then @state.low_mgdl, @state.high_mgdl = 70.0, 180.0
    end
    true
  end

  def step_range(attribute, direction)
    units = @state.units
    step = Glucose::Units.step_mgdl(units) * direction
    value = @state.public_send(attribute) + step
    gap = Glucose::Units.min_gap_mgdl

    if attribute == :low_mgdl
      bounds = Glucose::Units.low_bounds_mgdl
      ceiling = [ @state.high_mgdl - gap, bounds.end ].min
      @state.low_mgdl = Glucose::Units.snap(value.clamp(bounds.begin, ceiling), units: units)
    else
      bounds = Glucose::Units.high_bounds_mgdl
      floor = [ @state.low_mgdl + gap, bounds.begin ].max
      @state.high_mgdl = Glucose::Units.snap(value.clamp(floor, bounds.end), units: units)
    end
  end

  def apply_nightscout_fields
    return true unless params[:onboarding]&.key?(:nightscout_url)
    @state.nightscout_url = field(:nightscout_url).to_s.strip
    @state.nightscout_secret = field(:nightscout_secret).to_s.strip.presence
    @state.nightscout_status = nil
    true
  end

  # Continue on the Nightscout step probes the instance inline, so the user
  # finds out here rather than after the account exists (SPEC §5.3).
  def connect_nightscout
    apply_nightscout_fields
    if @state.nightscout_url.blank?
      flash.now[:alert] = "Paste the address of your Nightscout site."
      return render :show, status: :unprocessable_entity
    end

    result = Nightscout::Probe.run(url: normalized_url, secret: @state.nightscout_secret)
    @state.nightscout_url = normalized_url
    @state.nightscout_status = result.status
    @state.nightscout_auth_kind = result.auth_kind
    @state.nightscout_empty = result.empty_source?
    @state.nightscout_timezone = result.timezone
    @state.save(session)

    if result.ok?
      redirect_to_step(@state.next_step(@step))
    else
      flash.now[:alert] = result.error
      render :show, status: :unprocessable_entity
    end
  end

  def normalized_url
    NightscoutConnection.new(url: @state.nightscout_url).tap(&:valid?).url
  end

  def create_account
    @state.timezone = field(:timezone).presence || @state.timezone
    @state.save(session)

    result = Onboarding::Completion.new(@state, credential: submitted_credential,
                                                challenge: stashed_challenge,
                                                user_agent: request.user_agent).run

    if result.ok?
      restore = @state.berry_signed_id if @state.berry_staged?
      Onboarding::State.clear(session)
      # The plaintext existed only here, and its job is done: the account owns
      # the credential now (SPEC §3.13).
      session.delete(:upload_password)
      sign_in(result.user, passkey: result.passkey)
      # After the sign-in, which starts the session afresh: the setup screen
      # may have to try the restore again, and by then the wizard's state is
      # gone. This is all it needs to find the file.
      session[:berry_restore] = restore if restore
      redirect_to after_account_path
    else
      flash.now[:alert] = result.error
      @step = "account"
      render :show, status: :unprocessable_entity
    end
  end

  # Where the new account goes next: the setup screen, except on a host with no
  # terminal, where the nightly backup's key is made first, in the browser,
  # because there is no terminal to make it in (SPEC §13.3). Skipped when a key
  # is already kept, as after a restore onto the same volume.
  def after_account_path
    return backup_key_path(first: 1) if Backup::Hosted.on? && !Backup::Recipient.kept?

    onboarding_path(step: "setup")
  end

  def redirect_to_step(step) = redirect_to onboarding_path(step: step)

  def load_state
    @state = Onboarding::State.load(session)
    return unless (@state.berry_staged? && @state.berry_blob.nil?) || (@state.berry_locked? && @state.berry_locked_blob.nil?)

    # The file is gone (the nightly sweep takes unattached ones after a day), so
    # the wizard is what it would be had none been chosen.
    @state.forget_berry!
    @state.save(session)
  end

  # The staged file the setup screen may have to restore again.
  def restore_blob
    return nil if session[:berry_restore].blank?
    ActiveStorage::Blob.find_signed(session[:berry_restore])
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    nil
  end

  # Onboarding is unreachable the moment an account exists (SPEC §6.1) — except
  # for the success dialog, which the freshly signed-in user still needs.
  def setup_link = @setup_link

  helper_method :setup_link

  def upload_password = session[:upload_password]

  helper_method :upload_password

  # The setup screen runs *after* the account exists and after sign-in - it is
  # the first session, not a leftover of the wizard - so it stays reachable
  # until it hands over (SPEC §8.1).
  def refuse_once_an_account_exists
    return unless User.exists?
    return if signed_in? && Current.user.setup_finished_at.nil? && setup_surface?

    # Signed in, the wizard is behind you — and the browser's Back button walks
    # straight into it, because every step you answered is still in the history.
    # There is no secret to keep from someone who already has the account, so
    # this is a door home rather than a 404 in their face.
    return redirect_to(root_path) if signed_in?

    # Signed out, the answer stays "there is nothing here". Whether this
    # deployment has an account is not a stranger's to learn (SPEC §6.1).
    raise ActionController::RoutingError, "Not Found"
  end

  # Setting up is done at a computer (SPEC §8.1): nobody installs a server from
  # a phone, so a phone arrives here only because someone sent it the setup
  # link, and a card of questions with a passkey at the end is the wrong thing
  # to meet on a small screen. It gets one page that says so, and the same link
  # works on the computer — the link is not single-use and opening it on a
  # phone spends nothing, because the welcome step creates nothing.
  #
  # Only while there is no account. Afterwards the same phone is the whole
  # point — it signs in, and may even be on the setup screen — and what a
  # stranger learns about this deployment is decided above, not here.
  #
  # A shut door and not a lock: the answer is the browser's own word for what
  # it is, and a phone asking for the desktop site or an iPad gets the wizard,
  # at a width it can use. Nothing here is secret; the setup link is what keeps
  # strangers out (SPEC §6.1).
  def ask_for_a_computer
    return unless User.none?
    return unless DeviceName.phone?(request.user_agent)

    if request.get? || request.head?
      render :computer
    else
      head :forbidden
    end
  end

  SETUP_SURFACES = %w[setup import].freeze

  def setup_surface?
    return true if %w[setup_progress enter recheck new_password first_reading restore_again].include?(action_name)

    SETUP_SURFACES.include?(params[:step].to_s)
  end
end
