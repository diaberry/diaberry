module Beacon
  # API v3, at the origin root - the door AndroidAPS uploads through
  # (SPEC §5.16).
  #
  # AAPS's NSClientV3 plugin is v3 end to end, reads and writes alike, with no
  # v1 path anywhere in it and no fallback. So this is not a richer API than
  # `/api/v1` and not a second set of tables: it is the same `Intake`, the same
  # `Query` and the same `Nightscout::Mapper` underneath, answering a different
  # dialect. Nothing here branches on which app is uploading.
  #
  # Two rules this door lives or dies by. **A create answers bare and a GET
  # answers enveloped** - mixing them up leaves `identifier` null on the phone
  # and the record uploads forever. And **`/api/v3/version` is deliberately not
  # routed here**: nightguard probes it and reads the 404 as "use v1 instead",
  # which is the fallback that makes it work at an address where the token is
  # not in the path (§5.14). AAPS never asks for it - it reads the version off
  # `status` - so the two reconcile.
  #
  # Like the v1 door, this one is **shut, not absent, in Sidecar**: every
  # request answers 401 rather than 404, so an app still pointed here after a
  # switch back is told its password is no good rather than left believing its
  # readings are landing. A share token never opens it - v3 at the root is the
  # uploader's door and reads nothing on a follower's behalf.
  class V3DoorController < DoorController
    include UploaderCredential

    before_action :authenticate!
    # The same two budgets as the v1 door, chosen by what the request
    # authenticated as. Nothing but the uploader gets in here at all, so the
    # second one only ever counts refusals.
    rate_limit to: UPLOADER_BUDGET, within: 1.minute, name: "uploader",
               by: -> { request.remote_ip },
               with: -> { render_status(429, "Too Many Requests") },
               if: -> { @credential.present? }
    rate_limit to: ANONYMOUS_BUDGET, within: 1.minute,
               by: -> { request.remote_ip },
               with: -> { render_status(429, "Too Many Requests") },
               if: -> { @credential.nil? }

    # Not `status`: `ActionController::Metal` already defines that, so Rails
    # excludes it from `action_methods` and would never dispatch to it.
    def site_status = render_json Serializers::V3Write.status

    # Where a delta sync starts. `MAX(updated_at)` per table, which is the
    # `srvModified` semantic v3 wants and what `history/{from}` pages by.
    def last_modified
      render_json Serializers::V3Write.last_modified(
        "entries" => newest(GlucoseReading),
        "treatments" => newest(Treatment),
        "devicestatus" => newest(DeviceStatusDocument),
        "profile" => newest(BasalProfile)
      )
    end

    private

    def newest(model)
      at = model.maximum(:updated_at)
      at ? Serializers.ms(at) : 0
    end

    def authenticate!
      @credential = uploader_credential

      return refuse if @credential.nil? || user_is_sidecar? ||
                       (@credential.pending? && User.exists?)

      Current.user = User.sole_user
      FailureCounter.forget(request.remote_ip)
    end
  end
end
