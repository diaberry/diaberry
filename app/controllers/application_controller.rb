class ApplicationController < ActionController::Base
  include Authentication
  include SetupAuthorization
  include WindowParams

  include ModernBrowsersOnly

  before_action :never_store_health_data

  private

  # SPEC §11.6 asks for private, max-age=300 on the data screens. A stored
  # max-age means a browser will paint a signed-out person's diary from its own
  # cache — unacceptable for health data — so this asks for revalidation
  # instead. ETags still turn an unchanged page into a 304, which is where the
  # saving actually came from.
  def never_store_health_data
    return if request.path.start_with?("/assets")
    expires_in 0, public: false, must_revalidate: true
  end

  # The install banner is drawn by the layout, so it rides on pages that answer
  # with an ETag — and its state lives in a cookie and in the passkey count,
  # neither of which any of those etags would otherwise notice. Without this,
  # dismissing it is answered with a 304 and the browser paints the page that
  # still had the banner in it (SPEC §7.5, §11.6).
  def install_banner_state = helpers.show_install_banner?

  # The tour's popup is drawn by the layout too, and the one thing that moves it
  # is a PATCH the page's own rows know nothing about. Without this in the key,
  # finishing the tour is answered with a 304 and the browser paints the page
  # that still has the popup in it (SPEC §8.13, §11.6). The Therapy step's card
  # says one more thing until the sheet is started, which starting it moves.
  def tour_state = helpers.show_tour? ? [ true, helpers.tour_sheet_started? ] : false

  # A timestamp in an ETag key, at full precision. `to_s` on a time rounds to
  # the whole second, and Rails builds the key from `to_s` — so two changes
  # inside one second produce the same key. That is not a theoretical window: a
  # person who opens a row and saves an edit half a second later would be
  # answered with the version from before their own edit (SPEC §11.6). Rails'
  # own record cache keys use `:usec` for exactly this reason.
  def cache_stamp(time) = time&.to_fs(:usec)

  # Diary, Patterns and the report builder all share one window (SPEC §8.0).
  def default_url_options
    return {} unless @window
    @window.to_params.symbolize_keys
  end
end
