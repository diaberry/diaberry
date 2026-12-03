class NightscoutConnectionController < ApplicationController
  include ProfilePage

  # Said when the address was changed, the secret field left blank, and the new
  # address turned it away: it did not get the saved one, so "the secret is
  # wrong" would blame something nobody typed.
  WANTS_A_SECRET = "That address asks for a secret. Type it in — the saved one only ever goes " \
                   "to the address it was saved for.".freeze

  # Saving a Nightscout site re-runs the connect probe (SPEC §5.3), so a wrong
  # address or secret is reported here rather than left to the poll to discover
  # quietly.
  def update
    @connection = Current.user.nightscout_connection || Current.user.build_nightscout_connection
    @connection.url = connection_params[:url]
    # A blank secret field means "leave it alone", so the stored secret never
    # has to be rendered back into the page to survive an edit. Alone for the
    # same site only: the secret was typed for one address, and sent to another
    # it would hand that Nightscout's admin credential to whoever runs the new
    # one. A new address starts without it, and the probe says if it wants one.
    if connection_params[:api_secret].present?
      @connection.api_secret = connection_params[:api_secret]
    elsif !@connection.same_site_as_saved?
      secret_left_behind = @connection.api_secret_in_database.present?
      @connection.api_secret = nil
    end

    if @connection.url.blank?
      return reject("Paste the address of your Nightscout site.")
    end

    unless @connection.valid?
      return reject(@connection.errors.full_messages.first)
    end

    result = Nightscout::Probe.run(url: @connection.url, secret: @connection.api_secret)
    unless result.ok?
      return reject(WANTS_A_SECRET) if secret_left_behind && result.status == "unauthorized"

      return reject(result.error)
    end

    first_connection = @connection.new_record?
    @connection.assign_attributes(
      status: "ok", auth_kind: result.auth_kind, last_error: nil,
      empty_source: result.empty_source?, timezone: result.timezone,
      # The probe just answered, so whatever the poll had been backing off from
      # is over (SPEC §5.5).
      consecutive_failures: 0
    )
    @connection.save!

    # A brand new connection walks the history; an existing one only catches
    # up, and deeply. Either depth would reach the whole gap — the window
    # starts at the last *successful* sync — but only the deep one re-reads
    # `profile.json`, and a connection that was just repaired is exactly where
    # the basal schedule may have moved, or be a different instance's.
    if first_connection || !GlucoseReading.exists?
      BackfillJob.perform_later
    else
      SyncNightscoutJob.perform_later("deep")
    end

    # Back into the Manage panel, with the sentence in it: this form lives in
    # the source section's frame (§8.8.4).
    redirect_to profile_path(manage: 1), flash: { source_note: notice_for(result) }
  end

  # "Check again" on the empty diary, and "Refresh now" in Profile. Both only
  # ever enqueue work; the status dot reports what happened (SPEC §8.8).
  #
  # A person pressing this means "go and get everything I might have missed",
  # so it asks for the deep sweep rather than the poll's quarter of an hour,
  # and it clears the backoff: pressing it is also how you say "try again now"
  # to an instance the poll has stood down from (SPEC §5.5).
  def refresh
    connection = Current.user.nightscout_connection
    if connection.nil?
      return redirect_to profile_path(manage: params[:manage].presence),
                         **refused("There is no Nightscout site to check yet.")
    end

    connection.update!(consecutive_failures: 0)

    # A walk that is waiting to try again is the walk to start, and one that is
    # under way is the walk that is there: the connection either has left
    # behind is not "ok", which would start a second one beside it.
    if try_waiting_walk_now || Nightscout::Backfill.running?
      # nothing more to enqueue
    elsif connection.empty_source? || connection.status != "ok"
      BackfillJob.perform_later
    else
      SyncNightscoutJob.perform_later("deep")
    end

    # From the panel, the answer belongs in the panel — and `redirect_back`
    # inside a frame would come back to the page's own URL, with the panel shut.
    if params[:manage].present?
      return redirect_to profile_path(manage: 1),
                         flash: { source_note: "Looking for new readings now." }
    end

    redirect_back fallback_location: profile_path, notice: "Looking for new readings now."
  end

  # "Try now" on a history walk that stopped for want of an answer and is
  # waiting to try again (SPEC §5.4): on the setup screen, on the diary's
  # progress panel and in the Manage panel. It starts a walk at once, which
  # carries on from the saved place and has three days of tries of its own,
  # like any walk started by hand. Pressed too late, or twice, it finds no
  # walk waiting and does nothing.
  def try_now
    connection = Current.user.nightscout_connection
    if connection.nil?
      return redirect_to profile_path(manage: 1),
                         flash: { source_note: "There is no Nightscout site to try yet." }
    end

    connection.update!(consecutive_failures: 0)
    try_waiting_walk_now

    # The screen they pressed it on shows a walk under way, which is its own
    # answer; only the panel, which has no line for that, gets a sentence.
    return redirect_to profile_path(manage: 1), flash: { source_note: "Trying again now." } if params[:manage].present?

    redirect_back fallback_location: diary_path
  end

  # "Last 3 months" and "Everything I have" in the Manage panel. Nothing after
  # onboarding reaches further back than the first walk did — the poll and the
  # sweep both cover a couple of days, and Save starts a default-sized walk — so
  # an account set up with two weeks stayed at two weeks for good. This is the
  # same job the onboarding chip enqueues, with the same targets, and it is
  # idempotent: everything already here is upserted, only the gaps are new
  # (SPEC §5.4, §8.8.4).
  HISTORY_RANGES = { "3m" => 90, "all" => Nightscout::Backfill::EVERYTHING }.freeze

  def history
    connection = Current.user.nightscout_connection
    if connection.nil?
      return redirect_to profile_path(manage: 1),
                         flash: { source_note: "There is no Nightscout site to bring history from yet." }
    end

    target = HISTORY_RANGES[params[:range].to_s]
    if target.nil?
      return redirect_to profile_path(manage: 1), flash: { source_note: "Pick how far back to go." }
    end

    # One walk at a time: the two jobs share a semaphore, so a second one would
    # only queue behind the first and then repeat its work. A walk that is
    # waiting to try again is still that walk (SPEC §5.4).
    if Nightscout::Backfill.running? || Nightscout::Backfill.waiting?
      return redirect_to profile_path(manage: 1),
                         flash: { source_note: "Still bringing history across. Give it a minute." }
    end

    connection.update!(consecutive_failures: 0)
    BackfillJob.perform_later(target_days: target)

    note = target >= Nightscout::Backfill::EVERYTHING ?
      "Bringing everything your Nightscout still keeps across. The older years arrive behind you." :
      "Bringing your last three months across."
    redirect_to profile_path(manage: 1), flash: { source_note: note }
  end

  private

  # The walk that was waiting, started now. Whether there was one.
  def try_waiting_walk_now
    target = Nightscout::Backfill.begin_again
    return false if target.nil?

    BackfillJob.perform_later(target_days: target)
    true
  end

  # The empty diary's "Check again" has a page to say this on; the panel does
  # not (§8.8.4).
  def refused(message)
    return { flash: { source_note: message } } if params[:manage].present?

    { alert: message }
  end

  def connection_params
    params.expect(nightscout_connection: [ :url, :api_secret ])
  end

  # The typed values stay on screen; whatever was working before is untouched.
  def reject(message)
    @connection_error = message
    flash.now[:alert] = message
    load_profile_page
    render "profile/show", status: :unprocessable_entity
  end

  def notice_for(result)
    if result.empty_source?
      "Connected. There are no readings there yet — come back after 14 days."
    else
      "Connected. Your readings are on their way in."
    end
  end
end
