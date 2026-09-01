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

    # The four collections this door writes, and where each of them lands. One
    # map rather than four near-identical actions: there is no per-app branch
    # here and no room for one.
    INTAKE = { entries: :entries, treatments: :treatments,
               devicestatus: :devicestatus, profile: :profiles }.freeze
    MODELS = { entries: GlucoseReading, treatments: Treatment,
               devicestatus: DeviceStatusDocument, profile: BasalProfile }.freeze
    # Only the two collections AAPS edits and deletes by identifier.
    REMOVE = { entries: :delete_entry_by_id, treatments: :delete_treatment_by_id }.freeze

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

    # ---- writes ----------------------------------------------------------
    #
    # **One document per request, never an array**: NSClientV3 uploads one HTTP
    # request per record, ten milliseconds apart, and reads `identifier` off
    # each answer before it advances its cursor. An array would be a v1 habit
    # this dialect does not have.

    def create_entries = create(:entries)

    def create_treatments = create(:treatments)

    def create_devicestatus = create(:devicestatus)

    def create_profile = create(:profile)

    # An edit. AAPS sends the whole document back, so the patch is merged over
    # what is stored rather than replacing it, and the mapper reads the result:
    # a correction is a correction whichever field moved.
    def update_entry = amend(:entries)

    def update_treatment = amend(:treatments)

    def destroy_entry = remove(:entries)

    def destroy_treatment = remove(:treatments)

    private

    def create(collection)
      document = single_document
      return render_status(400, "Bad Request") if document.nil?

      intake = Intake.new(user: User.sole_user, credential: @credential)
      known = already_here?(collection, intake.identifier_for(collection, document))
      echoed = intake.public_send(INTAKE.fetch(collection), [ document ]).first
      intake.finish!

      answer_the_create(collection, echoed["_id"], known)
    end

    def amend(collection)
      row = MODELS.fetch(collection).find_by(source_uid: params[:identifier])
      # 404 is success to AAPS, and the only honest answer for a document that
      # is not here: it treats 2xx and 404 alike and moves its cursor on.
      return render_status(404, "Not Found") if row.nil?

      merged = stored_document(collection, row).merge(single_document || {})
      intake = Intake.new(user: User.sole_user, credential: @credential)
      moved_to = intake.identifier_for(collection, merged)
      intake.public_send(INTAKE.fetch(collection), [ merged ])
      # An edit that moves the key the row is filed under leaves the old row
      # behind, and the same reading twice is not what a correction means.
      intake.public_send(REMOVE.fetch(collection), row.source_uid) if moved_to != row.source_uid
      intake.finish!

      render_json({})
    end

    def remove(collection)
      intake = Intake.new(user: User.sole_user, credential: @credential)
      removed = intake.public_send(REMOVE.fetch(collection), params[:identifier])
      intake.finish!

      return render_status(404, "Not Found") if removed.zero?

      render_json({})
    end

    # A create is answered **bare** - no `{status, result}` envelope. AAPS
    # parses it straight into `CreateUpdateResponse`, so an envelope leaves
    # `identifier` null, the record is never marked synced, and it uploads
    # again on every cycle forever.
    def answer_the_create(collection, identifier, known)
      stamp = server_modified(collection, identifier)

      if known
        render_json Serializers::V3Write.deduplicated(identifier, stamp)
      else
        render_json Serializers::V3Write.created(identifier, stamp), status: :created
      end
    end

    def already_here?(collection, identifier)
      identifier.present? && MODELS.fetch(collection).exists?(source_uid: identifier)
    end

    # The row's own `updated_at`, which is what `srvModified` means everywhere
    # else in v3. A document that mapped to no row was still answered for, and
    # for that one the stamp is now.
    def server_modified(collection, identifier)
      row = MODELS.fetch(collection).find_by(source_uid: identifier)
      Serializers.ms(row&.updated_at || Time.current)
    end

    # What an edit is merged over: v1's own document for the collection, which
    # is what a follower would have been handed and what the mapper reads back.
    def stored_document(collection, row)
      collection == :treatments ? Serializers::Treatments.document(row) : Serializers::Entries.document(row)
    end

    # Never an array, and never a 400 over the shape of a field: the v1 door's
    # tolerance is the model, and AAPS gives up for good on a body that says
    # a field "cannot be modified by the client".
    def single_document
      document = payload.is_a?(Array) ? payload.first : payload
      document.is_a?(Hash) ? document : nil
    end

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
