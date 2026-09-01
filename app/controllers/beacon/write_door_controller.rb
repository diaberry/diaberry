module Beacon
  # The door an AID uploads through (SPEC §5.10).
  #
  # In Default mode Diaberry *is* the Nightscout the app is configured with, so
  # this speaks Nightscout's dialect exactly - including the parts that look
  # odd. **Loop treats a POST as failed unless the answer is a JSON array of
  # the same length in the same order, each element carrying a string `_id`**,
  # and re-sends the batch until it gets one; that is why every write echoes.
  #
  # In Sidecar mode the door is **shut, not absent**: every request answers 401,
  # because an app still pointed here after a switch back should be told its
  # password is no good rather than left to think its data is landing.
  class WriteDoorController < DoorController
    include ServesCollections
    include UploaderCredential

    # A path we do not implement is answered without asking for a password:
    # there is nothing behind it to protect, and a 401 would tell a follower
    # app to keep trying credentials at an address that will never work.
    # The name a follower app shows for the connection it just made. There is
    # one upload password and no subject behind it, so it says what it is.
    SUBJECT = "uploader".freeze

    # What a **share** may ask for here (SPEC §5.14). A whitelist rather than a
    # list of forbidden writes: a new write action added later is refused by
    # default, which is the direction the mistake should fall in.
    READABLE_BY_SHARE = %w[site_status experiments_test verifyauth entries entries_current
                           treatments_index devicestatus_index profile_index
                           profile_current].freeze

    # `not_found` asks for no password because there is nothing behind it to
    # protect; `authorization_request` asks for none *here* because the password
    # it checks is in the request itself.
    before_action :authenticate!, except: [ :not_found, :authorization_request ]
    after_action :note_the_fetch
    # Two budgets for one address, chosen by what the request authenticated as
    # (SPEC §5.16): an AndroidAPS first connect is one request per record and
    # would spend 300 a minute in twenty seconds.
    rate_limit to: UPLOADER_BUDGET, within: 1.minute, name: "uploader",
               by: -> { request.remote_ip },
               with: -> { render_status(429, "Too Many Requests") },
               if: -> { @credential.present? }
    rate_limit to: ANONYMOUS_BUDGET, within: 1.minute,
               by: -> { request.remote_ip },
               with: -> { render_status(429, "Too Many Requests") },
               if: -> { @credential.nil? }
    # A share reading here is limited the way it is on the read door - per
    # share, so a household behind one router cannot lock each other out.
    #
    # Gated on the share this request actually authenticated as, never on
    # "a token was offered": an AID sends its password in the same `api-secret`
    # header a follower may send a token in, so keying off what was offered put
    # every Trio and Loop upload under a follower's limit and refused the 121st
    # in a minute. `authenticate!` is declared first, so @share is already
    # settled by the time this runs.
    rate_limit to: 120, within: 1.minute, name: "share",
               by: -> { @share&.id.to_s },
               with: -> { render_status(429, "Too Many Requests") },
               if: -> { @share.present? }

    # ---- writes --------------------------------------------------------

    def create_entries
      # Nightscout drops a single object with no date rather than guessing one,
      # and answers with an empty list.
      return render_json([]) if payload.is_a?(Hash) && payload["date"].blank?

      write { it.entries(documents) }
    end

    def create_treatments = write { it.treatments(documents) }

    # Loop's carb edit: one object in, the same object back.
    def update_treatments
      write { it.treatments([ payload ]).first }
    end

    def create_devicestatus = write { it.devicestatus(documents) }

    def create_profile = write { it.profiles(documents) }

    def update_profile
      write { it.profiles([ payload ]).first }
    end

    # ---- the handshake -------------------------------------------------

    # Nightscout's modern auth handshake (SPEC §5.13). The credential is the
    # last path segment rather than the `api-secret` header, so this
    # authenticates itself; everything the header would have refused, it
    # refuses, in the same words.
    def authorization_request
      credential = UploadCredential.authenticate_token(params[:auth_token])
      return refuse if credential.nil? || user_is_sidecar? ||
                       (credential.pending? && User.exists?)

      FailureCounter.forget(request.remote_ip)
      render_json Serializers::Authorization.document(
        token: params[:auth_token],
        subject: SUBJECT,
        permissions: Serializers::Authorization::EVERYTHING
      )
    end

    # ---- deletes -------------------------------------------------------

    def destroy_treatment
      write(status: :deleted) { it.delete_treatment_by_id(params[:id]) }
    end

    def destroy_treatments
      write(status: :deleted) { it.delete_treatments(Query.parse(params, collection: :treatments)) }
    end

    def destroy_entries
      write(status: :deleted) { it.delete_entries(Query.parse(params, collection: :entries)) }
    end

    private

    # False for a share, which is what `verifyauth` reports and the only thing
    # a follower app can use to know what it is holding.
    def can_write? = @share.nil?

    def write(status: :echo)
      intake = Intake.new(user: User.sole_user, credential: @credential)
      result = yield intake
      intake.finish!

      if status == :deleted
        render_json({ "acknowledged" => true, "deletedCount" => result })
      else
        render_json(result)
      end
    end

    def authenticate!
      @credential = uploader_credential

      # No upload password is not the end of it any more: a follower app that
      # discarded the path offers a share token instead (SPEC §5.14).
      return authenticate_as_a_share if @credential.nil?

      # The door is shut in Sidecar, and shut for a wizard's leftover credential
      # once an account exists by some other route.
      return refuse if user_is_sidecar? || (@credential.pending? && User.exists?)

      FailureCounter.forget(request.remote_ip)
    end

    # The same three questions the read door asks - is the token real, is this
    # share still one we serve, is the owner in Default - plus one this door
    # has to ask and that one does not: is this a **read**.
    def authenticate_as_a_share
      @share = Share.authenticate(offered_share_token)

      return refuse if @share.nil? || owner_is_sidecar?
      return refuse unless READABLE_BY_SHARE.include?(action_name)

      Current.user = User.sole_user
      FailureCounter.forget(request.remote_ip)
    end

    # `?token=` is Nightscout's own scheme and what xDrip4iOS appends; the raw
    # header is what nightguard sends on the calls it routes that way. Neither
    # is ever the upload password, which is only ever offered hashed (§6.6).
    def offered_share_token
      params[:token].presence ||
        request.headers["api-secret"].presence || request.headers["API-SECRET"].presence
    end

    # A share needs an owner to serve, where an upload does not: the wizard's
    # pending credential accepts writes before the account exists.
    def owner_is_sidecar?
      user = User.sole_user
      user.nil? || user.sidecar?
    end

    # Only what we actually served counts, the same rule as the read door.
    def note_the_fetch
      @share&.fetched! if response.successful?
    end
  end
end
