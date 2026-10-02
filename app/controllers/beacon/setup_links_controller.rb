module Beacon
  # Setting up one of your own things (SPEC §8.10).
  #
  # Two prefixes, one page: `/s/` is the app that uploads to Diaberry, `/d/` is
  # a screen that follows it. The design is the same because the job is - two
  # values to paste into a settings screen - and the two words that would be
  # untrue on a follower device are swapped.
  class SetupLinksController < PageController
    KINDS = { "s" => "upload_setup", "d" => "share_setup" }.freeze

    # Where the Nightscout settings live in each app, as a crumb trail.
    CRUMBS = {
      "Trio" => "Trio / Settings / Services / Nightscout",
      "Loop" => "Loop / Settings / Services / Add Service / Nightscout",
      "AndroidAPS" => "AndroidAPS / Config Builder / Synchronization / NSClientV3"
    }.freeze
    APP_CRUMBS = "Your app / Settings / Nightscout".freeze
    DEVICE_CRUMBS = "Your device / Settings / Nightscout".freeze

    before_action :load_link

    def show
      @state = @link&.page_state(@link && browser_key(@link)) || :ran_out
    end

    def reveal
      return redirect_to back_to_page if @link.nil? || @link.page_state(browser_key(@link)) != :intro

      bind!(@link)
      redirect_to back_to_page
    end

    private

    def load_link
      link = RevealLink.find_by_token(params[:link_token])
      # A link of the other kind is not this page's to open, and reads exactly
      # like one that never existed.
      @link = link if link && link.kind == KINDS[prefix]
    end

    def prefix = @prefix ||= KINDS.key?(params[:prefix]) ? params[:prefix] : "s"

    def back_to_page
      prefix == "d" ? share_setup_link_path(link_token: params[:link_token])
                    : upload_setup_link_path(link_token: params[:link_token])
    end

    # What the page calls the thing being set up: the AID for `/s/`, the name
    # the owner gave the screen for `/d/`.
    def subject
      return @link&.share&.name || "your device" if device?

      User.sole_user&.aid_label.presence || @link&.app_label.presence || "your app"
    end
    helper_method :subject

    def device? = prefix == "d"
    helper_method :device?

    def crumbs = device? ? DEVICE_CRUMBS : CRUMBS.fetch(subject, APP_CRUMBS)
    helper_method :crumbs
  end
end
