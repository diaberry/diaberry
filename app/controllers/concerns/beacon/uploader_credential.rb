module Beacon
  # The upload password, however a client chose to offer it (SPEC §5.10, §5.16).
  #
  # Three shapes, because three generations of client send three different
  # things: `api-secret` (Trio, Loop, and Nightscout's own scheme), `?secret=`,
  # and `Authorization: Bearer <token>`, which is what AndroidAPS sends on every
  # request once the v2 handshake has answered it. That handshake hands the
  # pasted credential straight back rather than minting a JWT (§5.13), so the
  # Bearer that arrives here is the **raw** password rather than a hash of it -
  # and `authenticate_token` is the form that takes both.
  module UploaderCredential
    extend ActiveSupport::Concern

    # A first connect is the AID's whole local history at one request per
    # record, ten milliseconds apart (`lib/reference/BEACON-DATA.md`,
    # AndroidAPS), which on a LAN is comfortably past 300 a minute - and a 429
    # aborts the round. So an authenticated uploader gets four times the budget
    # and everything else keeps the old one.
    #
    # Gated on what the request **authenticated as**, never on what was
    # offered: that is the same distinction the share limit is gated on, and
    # getting it wrong there is the one thing the share work broke.
    UPLOADER_BUDGET = 1200
    ANONYMOUS_BUDGET = 300

    private

    def uploader_credential
      UploadCredential.authenticate(offered_secret) ||
        UploadCredential.authenticate_token(offered_bearer)
    end

    def offered_secret
      request.headers["api-secret"].presence || request.headers["API-SECRET"].presence ||
        params[:secret].presence
    end

    # `Bearer` with nothing behind it is AndroidAPS's opening move: it sends an
    # empty one, expects the 401, and answers it with the handshake. Nothing
    # here treats that as an attempt at a password.
    def offered_bearer
      value = request.headers["Authorization"].to_s
      return nil unless value.start_with?("Bearer ")

      value.delete_prefix("Bearer ").strip.presence
    end

    def user_is_sidecar?
      user = User.sole_user
      user.present? && user.sidecar?
    end

    # A pending credential meeting an account is the wizard's leftover, and in
    # Default mode it is the key the phone was given at the connect step. It
    # used to be refused - "the wizard did not finish, so this is nobody's" -
    # and a Trio that had said *connected* on that step was answered 401 for
    # ever after, while the setup screen said it had not sent anything
    # (2026-09-10). `Onboarding::Completion` already claims whichever row it
    # finds; the door claiming it on the first request it would otherwise have
    # turned down is the same decision, made where it was missing (§5.10).
    # Sidecar is refused before this is reached: there the door is shut.
    def admit!(credential)
      credential.claim! if credential.pending? && User.exists?
    end

    def refuse
      FailureCounter.hit!(request.remote_ip)
      # Only a password that was offered and did not match: a share token in
      # the same header is the read door's business, and a request with no
      # credential at all is not a phone with the wrong one.
      UploadCredential.first&.saw_refusal! if a_password_was_offered?
      render_status(401, "Unauthorized", "description" => "Invalid/Missing")
    end

    def a_password_was_offered?
      @credential.nil? && (offered_secret.present? || offered_bearer.present?)
    end
  end
end
