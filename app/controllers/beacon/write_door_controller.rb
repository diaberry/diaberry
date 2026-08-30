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

    # A path we do not implement is answered without asking for a password:
    # there is nothing behind it to protect, and a 401 would tell a follower
    # app to keep trying credentials at an address that will never work.
    # The name a follower app shows for the connection it just made. There is
    # one upload password and no subject behind it, so it says what it is.
    SUBJECT = "uploader".freeze

    # `not_found` asks for no password because there is nothing behind it to
    # protect; `authorization_request` asks for none *here* because the password
    # it checks is in the request itself.
    before_action :authenticate!, except: [ :not_found, :authorization_request ]
    rate_limit to: 300, within: 1.minute, by: -> { request.remote_ip },
               with: -> { render_status(429, "Too Many Requests") }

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

    def can_write? = true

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
      @credential = UploadCredential.authenticate(offered_secret)

      return refuse if @credential.nil?
      # The door is shut in Sidecar, and shut for a wizard's leftover credential
      # once an account exists by some other route.
      return refuse if user_is_sidecar? || (@credential.pending? && User.exists?)

      FailureCounter.forget(request.remote_ip)
    end

    def offered_secret
      request.headers["api-secret"].presence || request.headers["API-SECRET"].presence ||
        params[:secret].presence
    end

    def user_is_sidecar?
      user = User.sole_user
      user.present? && user.sidecar?
    end

    def refuse
      FailureCounter.hit!(request.remote_ip)
      render_status(401, "Unauthorized", "description" => "Invalid/Missing")
    end
  end
end
