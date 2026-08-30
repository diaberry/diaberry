module Beacon
  # "{Name} asked you to look out for them." (SPEC §8.10)
  class InvitesController < PageController
    before_action :load_link

    def show
      @state = @link&.page_state(@link && browser_key(@link)) || :ran_out
      @share = @link&.share if @state == :ready
    end

    def reveal
      # Only from the intro. A second POST - a double tap, a resent form - must
      # not move the fifteen minutes, and must not unbind the browser that
      # already has it.
      return redirect_to back_to_page if @link.nil? || @link.page_state(browser_key(@link)) != :intro

      bind!(@link)
      redirect_to back_to_page
    end

    private

    # The token has to travel with the redirect or the page it lands on has
    # nothing to look up. Through the query string rather than the path,
    # because that is where the log filter can reach it - and Rails encodes it,
    # so nothing here can be steered somewhere else.
    def back_to_page = invite_path(link_token: params[:link_token])

    def load_link
      link = RevealLink.find_by_token(params[:link_token])
      # A token that never existed and one that ran out are the same page on
      # purpose: nothing here says which tokens are real.
      @link = link if link&.kind == "invite"
    end
  end
end
