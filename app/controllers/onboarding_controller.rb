class OnboardingController < ApplicationController
  include WebauthnCeremony

  layout "plain"

  allow_without_account

  # Outermost: a stranger on a gated deployment learns nothing about whether
  # there is an account here to find.
  before_action :require_setup_authorization
  before_action :refuse_once_an_account_exists
  before_action :load_state

  # Only the upload is worth limiting. It writes a blob to disk before any
  # account exists, and a small VPS has little disk to spare (SPEC §6.5) — but
  # nudging a target range is forty taps of a button, not an attack, so the
  # rest of the wizard is left alone.
  rate_limit to: 10, within: 1.minute,
             if: -> { params.dig(:onboarding, :photo).present? },
             with: -> { head :too_many_requests }

  def show
    @step = requested_step
    @created = params[:created].present?
  end

  def update
    @step = requested_step

    case params[:action_name]
    when "back"   then redirect_to_step(@state.previous_step(@step))
    when "skip"   then skip_step
    when "create" then create_account
    when "stay"   then apply_and_stay
    else advance
    end
  end

  private

  MISSING = {
    "name" => "A name, so your reports have one on them.",
    "dob"  => "A date of birth: every report carries one."
  }.freeze

  def requested_step
    step = params[:step].presence_in(Onboarding::State::STEPS) || "welcome"
    # You cannot skip ahead to the summary before there is anything to summarise.
    step == "done" && !@state.ready_to_create? ? "name" : step
  end

  def advance
    return connect_nightscout if @step == "nightscout"

    ok = apply_step
    unless ok && @state.complete?(@step)
      # Otherwise Continue looks broken rather than refused.
      flash.now[:alert] ||= MISSING.fetch(@step, "This one is needed before moving on.")
      return render :show, status: :unprocessable_entity
    end
    redirect_to_step(@state.next_step(@step))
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
      when "name"       then apply_name
      when "photo"      then attach_photo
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
    unless file.respond_to?(:open) && file.content_type.to_s.start_with?("image/")
      return refuse_photo("That does not look like a photo. A JPG or PNG works.")
    end
    return refuse_photo("That photo is larger than 5 MB. A smaller one, please.") if file.size > 5.megabytes

    # A second upload replaces the first rather than stacking up behind the
    # nightly sweep of unattached blobs.
    forget_photo

    blob = ActiveStorage::Blob.create_and_upload!(io: file.open, filename: file.original_filename,
                                                 content_type: file.content_type)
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
  def apply_units
    @state.units = field(:units).presence_in(Glucose::Units::ALL) || @state.units
    true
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
      redirect_to_step(@state.next_step("nightscout"))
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
      Onboarding::State.clear(session)
      sign_in(result.user, passkey: result.passkey)
      redirect_to onboarding_path(step: "done", created: 1)
    else
      flash.now[:alert] = result.error
      @step = "done"
      render :show, status: :unprocessable_entity
    end
  end

  def redirect_to_step(step) = redirect_to onboarding_path(step: step)

  def load_state
    @state = Onboarding::State.load(session)
  end

  # Onboarding is unreachable the moment an account exists (SPEC §6.1) — except
  # for the success dialog, which the freshly signed-in user still needs.
  def refuse_once_an_account_exists
    return unless User.exists?
    return if signed_in? && params[:created].present?
    raise ActionController::RoutingError, "Not Found"
  end
end
