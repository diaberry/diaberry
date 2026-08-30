module Beacon
  # The door a follower reads through (SPEC §5.11).
  #
  # The path *is* the credential: `/b/<token>` is both where the data is and
  # the permission to read it, which is what lets a follower app need nothing
  # but one string. `Beacon::TokenToQuery` has already moved the token out of
  # the path by the time this runs, so nothing here or downstream logs it.
  #
  # **Read only, and only what the loop itself produced.** Diaberry's own half -
  # the diary's tags, the notes, the questions for a clinic visit - is not here
  # and has no route that could serve it. That is the promise the invite page
  # makes to the person receiving the link, and it is kept by there being
  # nothing to serve rather than by a filter someone could get wrong.
  class ReadDoorController < DoorController
    include ServesCollections

    # The known collections, so a POST to one of them can be told it is the
    # wrong verb rather than that the address does not exist.
    KNOWN = %w[status experiments/test verifyauth entries entries/sgv entries/current
               treatments devicestatus profile profile/current].freeze

    before_action :load_share
    after_action :note_the_fetch

    # Per share rather than per address: a household behind one router should
    # not lock each other out, and a runaway app should not lock out the rest.
    rate_limit to: 120, within: 1.minute, by: -> { params[:share_token].to_s },
               with: -> { render_status(429, "Too Many Requests") }

    # A path we do not answer is 404; a path we do answer, asked the wrong way,
    # is 405 - and neither says anything about whether the token was real.
    def not_found
      return render_status(405, "Method Not Allowed") if KNOWN.include?(params[:path].to_s)

      render_status(404, "Not Found")
    end

    private

    def can_write? = false

    def load_share
      @share = Share.authenticate(params[:share_token])

      # 404 rather than 401 for every refusal: a removed share, a dormant one
      # and a token that never existed are the same answer, so nothing here can
      # be used to find out which tokens are real.
      return refuse if @share.nil? || owner_is_sidecar?

      # The serializers ask for the owner's units and range.
      Current.user = User.sole_user
    end

    def owner_is_sidecar?
      user = User.sole_user
      user.nil? || user.sidecar?
    end

    def note_the_fetch = @share&.fetched!

    def refuse
      FailureCounter.hit!(request.remote_ip)
      render_status(404, "Not Found")
    end
  end
end
