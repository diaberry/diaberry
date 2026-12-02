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
               treatments devicestatus profile profiles profile/current].freeze

    before_action :load_share
    after_action :note_the_fetch

    # Per share rather than per address: a household behind one router should
    # not lock each other out, and a runaway app should not lock out the rest.
    #
    # Keyed on the token's digest, never the token: the count lives in the cache
    # store, which is a plain table, and the token is the permission to read
    # (SPEC §6.6). The digest also keeps the key one fixed length however long
    # an address someone sends.
    rate_limit to: 120, within: 1.minute, by: -> { Beacon::Secret.digest(params[:share_token].to_s) },
               with: -> { render_status(429, "Too Many Requests") }

    # ---- API v3 (SPEC §5.15) ---------------------------------------------
    #
    # Only here, never at the origin root: nightguard reads a 404 on the version
    # probe as "use v1 instead", and that fallback is what makes it work at an
    # address where the token is not in the path (§5.14).

    def v3_version = render_json Serializers::V3.version

    def v3_entries
      render_json Serializers::V3.entries(v3_query(:entries).readings)
    end

    def v3_treatments
      render_json Serializers::V3.treatments(v3_query(:treatments).treatments)
    end

    def v3_devicestatus
      render_json Serializers::V3.devicestatus(v3_query(:devicestatus).devicestatus)
    end

    # Nightscout's modern auth handshake, which a real follower app asks for
    # before it will use anything else (SPEC §5.13).
    #
    # **The token in the last path segment is ignored.** The path was already
    # resolved through `Share.authenticate` before this ran, and what an app put
    # in its own token field is whatever its settings screen collected - which
    # §5.11 already ignores rather than rejects, for `api-secret`, `?token=` and
    # `Authorization` alike. An app that guessed wrong should still connect; a
    # wrong *address* is still 404, like every other refusal here.
    def authorization_request
      render_json Serializers::Authorization.document(
        token: @share.token,
        subject: @share.name,
        permissions: Serializers::Authorization::READ_ONLY
      )
    end

    # A path we do not answer is 404; a path we do answer, asked the wrong way,
    # is 405 - and neither says anything about whether the token was real.
    def not_found
      return render_status(405, "Method Not Allowed") if KNOWN.include?(params[:path].to_s)

      render_status(404, "Not Found")
    end

    private

    def can_write? = false

    def v3_query(collection) = Query.parse_v3(params, collection: collection)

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

    # Only what we actually served counts. A tapped address or a path we do not
    # answer is not a follower connecting, and it should not turn a share to
    # *Since <date>* on the owner's screen (SPEC §3.15).
    def note_the_fetch
      @share&.fetched! if response.successful?
    end

    def refuse
      FailureCounter.hit!(request.remote_ip)
      render_status(404, "Not Found")
    end
  end
end
