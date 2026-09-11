# Two controllers render profile/show: ProfileController, and
# NightscoutConnectionController when a connect attempt has to report an error
# without losing what was typed. They build the page's context from here so it
# cannot drift apart.
module ProfilePage
  extend ActiveSupport::Concern

  private

  def load_profile_page
    @connection ||= Current.user.nightscout_connection || Current.user.build_nightscout_connection
    @backfill = Nightscout::Backfill.progress
    @holdings = holdings
    @library = Tag.ordered.to_a
    @devices = Current.user.devices.recent.to_a
    @preview_readings = yesterdays_readings
    @credential = UploadCredential.first
    # Grouped here rather than in the view: `state` is derived, so grouping by
    # it is a decision about the list rather than about the markup (SPEC §8.9).
    @shares = Share.newest_first.with_attached_photo.to_a.group_by(&:group)
    # `||=` so a controller that has already decided what is being composed —
    # SharesController, when a create comes back with an error — keeps it.
    @composing ||= params[:add].presence_in(Share::KINDS)
    load_share_panel
    @source = Beacon::SourceState.for(Current.user)
    # The plaintext exists only in the response that minted or rotated it, and
    # this is where it is read (SPEC §6.6).
    @upload_password = flash[:upload_password]
    load_setup_link
  end

  # "Set it up from another device" in the Manage panel (SPEC §8.8.4). A live
  # `upload_setup` link — one nobody has opened, still within its week — has its
  # token on the row, so the URL is rebuilt on any GET; the wizard's precedent.
  # With none, a link is minted from the plaintext only the response that
  # rotated the password carries. With neither there is nothing to hand over,
  # and the panel says so instead of showing a code.
  def load_setup_link
    @setup_view = params[:self].presence_in(%w[qr link])
    return if @setup_view.nil? || !Current.user.default_mode?

    link = RevealLink.where(kind: "upload_setup").unrevealed.where(expires_at: Time.current..).first
    if link.nil? && @upload_password.present?
      link = RevealLink.mint!(kind: "upload_setup", secret: @upload_password,
                              app_label: Current.user.aid_label).first
    end
    @setup_link = link&.url
  end

  # The panel that shows an address or an invite. The plaintext token lives on
  # the row, so the URL can be rebuilt whenever the panel is opened; the setup
  # link's token cannot be, so it is carried in the flash from the action that
  # minted it (SPEC §8.10).
  def load_share_panel
    @panel_share = Share.find_by(id: params[:panel])
    return if @panel_share.nil?

    @panel_setup_view = params[:setup].presence_in(%w[qr link])
    @panel_setup_link = @panel_share.reveal_links.find_by(kind: "share_setup")&.url
  end

  # The recolouring strip shows a real day when there is one.
  def yesterdays_readings
    GlucoseReading.on(Current.today - 1).chronological.pluck(:value_mgdl).presence ||
      GlucoseReading.order(measured_at: :desc).limit(288).pluck(:value_mgdl).reverse.presence
  end

  # A count and a span, straight from the aggregates — cheap even with years of
  # data, because it never touches the readings table.
  def holdings
    {
      days: DayStat.count,
      readings: DayStat.sum(:readings_count),
      first: DayStat.minimum(:day),
      last: DayStat.maximum(:day)
    }
  end
end
