class NightscoutConnectionController < ApplicationController
  include ProfilePage

  # Saving a Nightscout site re-runs the connect probe (SPEC §5.3), so a wrong
  # address or secret is reported here rather than discovered by a silent job
  # twelve hours later.
  def update
    @connection = Current.user.nightscout_connection || Current.user.build_nightscout_connection
    @connection.url = connection_params[:url]
    # A blank secret field means "leave it alone", so the stored secret never
    # has to be rendered back into the page to survive an edit.
    if connection_params[:api_secret].present?
      @connection.api_secret = connection_params[:api_secret]
    end

    if @connection.url.blank?
      return reject("Paste the address of your Nightscout site.")
    end

    unless @connection.valid?
      return reject(@connection.errors.full_messages.first)
    end

    result = Nightscout::Probe.run(url: @connection.url, secret: @connection.api_secret)
    return reject(result.error) unless result.ok?

    first_connection = @connection.new_record?
    @connection.assign_attributes(
      status: "ok", auth_kind: result.auth_kind, last_error: nil,
      empty_source: result.empty_source?, timezone: result.timezone
    )
    @connection.save!

    # A brand new connection walks the history; an existing one only catches up.
    if first_connection || !GlucoseReading.exists?
      BackfillJob.perform_later
    else
      SyncNightscoutJob.perform_later
    end

    redirect_to profile_path, notice: notice_for(result)
  end

  # "Check again" on the empty diary, and "Refresh now" in Profile. Both only
  # ever enqueue work; the status dot reports what happened (SPEC §8.8).
  def refresh
    connection = Current.user.nightscout_connection
    if connection.nil?
      redirect_to profile_path, alert: "There is no Nightscout site to check yet."
      return
    end

    if connection.empty_source? || connection.status != "ok"
      BackfillJob.perform_later
    else
      SyncNightscoutJob.perform_later
    end

    redirect_back fallback_location: profile_path, notice: "Looking for new readings now."
  end

  private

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
