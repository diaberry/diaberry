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
    # **Every answer carries a checkpoint AAPS can read as a number.** Its
    # client parses `ETag` positionally and calls `toLong()` on it - on the
    # delta pages, and on `GET profile?sort$desc=date&limit=1`, the first-load
    # profile read. An answer with no `ETag` of its own gets Rack::ETag's MD5
    # instead, which is letters, and the parse throws; a thrown worker ends the
    # round, and the upload worker is the last link in that chain. A phone would
    # have uploaded once - Diaberry had no profile to hand back yet - and never
    # again (lib/reference/BEACON-DATA.md, "AndroidAPS", requirement 3). Only
    # this door: Loop and Trio speak v1, and a follower's v3 lives under the
    # share path.
    after_action :numeric_etag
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
    # How each collection is read out of a `Query::Parsed`, and how it is
    # written back into v3's envelope.
    READS = { entries: :readings, treatments: :treatments,
              devicestatus: :devicestatus, profile: :profiles }.freeze
    SERIALIZE = { entries: :entries, treatments: :treatments,
                  devicestatus: :devicestatus, profile: :profiles }.freeze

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

    # ---- reads -------------------------------------------------------------
    #
    # The download half of the sync, in v3's spelling. `Beacon::Query` already
    # understood `sort$desc=date`, `date$gt=` and `limit=`; these are the same
    # rows the v1 door and the read door serve, through the same parser.

    def entries = serve(:entries)

    def treatments = serve(:treatments)

    # The first-load profile read. AAPS stores this answer's `ETag` as its
    # profile checkpoint and pages `profile/history/{from}` from it after, so
    # it is the newest row's own `updated_at`, the same number a history page
    # would have given.
    def profile = serve(:profile)

    # A collection Diaberry has no table for, answered honestly rather than
    # left to 404. AAPS reads food and never writes it today - the upload is
    # commented out in its own source - so an empty list is the whole truth.
    def food = render_json Serializers::V3.envelope([])

    def entries_history = history(:entries)

    def treatments_history = history(:treatments)

    # Two hours deep, because that is what the ring buffer holds (SPEC §3.14).
    def devicestatus_history = history(:devicestatus)

    def profile_history = history(:profile)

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

    # **A food document is answered and thrown away**, and that is deliberate
    # (SPEC §5.16). Diaberry has no food table and no screen that would want
    # one, but a `404` on a create is the one refusal this client does not take
    # for an answer: it logs an error and re-uploads the same record on every
    # cycle for ever, where a 404 on an edit or a delete is read as success.
    # And the permission cannot be withheld either - `isFull()` checks all six
    # collections together, so a food that says no turns the whole sync off.
    #
    # So it is accepted, given an identifier, and dropped. That is the rule the
    # v1 door already lives by for an `mbg` fingerstick: echoed, with nowhere
    # to put it (§5.10). AAPS master never sends one; this is what happens if a
    # later version does.
    def create_food
      document = single_document
      return render_status(400, "Bad Request") if document.nil?

      render_json Serializers::V3Write.created(food_identifier(document),
                                               Serializers.ms(Time.current)),
                  status: :created
    end

    # An edit. AAPS sends the whole document back, so the patch is merged over
    # what is stored rather than replacing it, and the mapper reads the result:
    # a correction is a correction whichever field moved.
    def update_entry = amend(:entries)

    def update_treatment = amend(:treatments)

    def destroy_entry = remove(:entries)

    def destroy_treatment = remove(:treatments)

    private

    def read(collection)
      Query.parse_v3(params, collection: collection).public_send(READS.fetch(collection))
    end

    def serve(collection)
      rows = read(collection).to_a
      response.headers["ETag"] = etag_for(rows, Time.current)
      render_json Serializers::V3.public_send(SERIALIZE.fetch(collection), rows)
    end

    # What is left after the reads have stamped their own: `status`,
    # `lastModified`, `food`, and every write. Nothing parses these today, and
    # the one thing that must never happen is a letter where a number is read.
    def numeric_etag
      response.headers["ETag"] = %(W/"#{Serializers.ms(Time.current)}") if response.headers["ETag"].blank?
    end

    # A delta page, and the checkpoint that comes with it.
    #
    # **Hard deletes are not replayed here** - there are no tombstones, and a
    # row that is gone is simply absent from every page after it. That is
    # acceptable because the AID is the only writer of its own documents and
    # learns nothing from its own deletes coming back (SPEC §5.16).
    def history(collection)
      parsed = Query.parse_v3_history(params, collection: collection, from: params[:from])
      rows = parsed.public_send(READS.fetch(collection)).to_a
      response.headers["ETag"] = etag_for(rows, parsed.modified_since)

      render_json Serializers::V3.public_send(SERIALIZE.fetch(collection), rows, stamped: true)
    end

    # The checkpoint the client stores, and it reads it **positionally** -
    # `substring(3, length - 1)` - so the weak-validator wrapping is load
    # bearing rather than decoration. An empty page hands the checkpoint back
    # unchanged rather than no header at all, which Gson would read as null.
    #
    # Rounded up, and in exact arithmetic: `updated_at` is SQLite's own clock
    # to the millisecond, and `(t.to_f * 1000)` lands either side of the whole
    # number depending on the value. Rounding down there means the newest row
    # is handed back on every cycle for ever; `to_r` cannot drift.
    def etag_for(rows, from)
      newest = rows.filter_map { it.updated_at }.max
      %(W/"#{((newest || from).to_r * 1000).ceil}")
    end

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

    # Whatever the client filed it under, or one minted for it - the only thing
    # that matters is that a create never answers without one.
    def food_identifier(document)
      document["identifier"].presence || document["_id"].presence || SecureRandom.uuid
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

      return refuse if @credential.nil? || user_is_sidecar?

      admit!(@credential)
      Current.user = User.sole_user
      FailureCounter.forget(request.remote_ip)
    end
  end
end
