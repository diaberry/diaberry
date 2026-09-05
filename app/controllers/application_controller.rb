class ApplicationController < ActionController::Base
  include Authentication
  include SetupAuthorization
  include WindowParams

  allow_browser versions: :modern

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
