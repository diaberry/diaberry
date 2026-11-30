# The card that asks about a trip when the device is on another clock
# (SPEC §7.6). The server can only say which clock Diaberry expects; the
# device's own is known only to the browser, so the card is rendered hidden
# and `time-zone-card` decides.
module TimeZoneCardHelper
  # Signed in and past setup, and not while a trip is running — the return
  # date already ends one — nor with the time zone window already open.
  def show_time_zone_card?
    return false if Current.user.nil? || Current.user.setup_finished_at.nil?
    return false if controller_name == "onboarding" || params[:tz].present?
    # Waits for the tour's popup, which asks first (SPEC §8.13).
    return false if show_tour?

    Current.zones.stretch_at(Time.current).kind == :home
  end
end
