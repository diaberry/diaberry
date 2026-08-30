module Beacon
  # The GETs, answered from our own tables (SPEC §5.11).
  #
  # Shared by both doors on purpose: a follower app cannot tell which one it is
  # talking to, and the owner's own app pointed at `/api/v1` must see exactly
  # what a follower pointed at `/b/<token>/api/v1` sees.
  module ServesCollections
    extend ActiveSupport::Concern

    # Not `status`: `ActionController::Metal` already defines that, so Rails
    # excludes it from `action_methods` and would never dispatch to it.
    def site_status
      render_json Serializers::Status.document(User.sole_user || User.new)
    end

    def experiments_test
      render_json({ "status" => 200, "message" => "OK" })
    end

    def verifyauth
      render_json({
        "status" => 200,
        "message" => {
          "canRead" => true, "canWrite" => can_write?, "isAdmin" => false,
          "message" => "OK", "rolefound" => "FOUND", "permissions" => "ROLE"
        }
      })
    end

    def entries
      render_json Serializers::Entries.collection(query(:entries).readings)
    end

    def entries_current
      render_json Serializers::Entries.collection(
        GlucoseReading.order(measured_at: :desc).limit(1)
      )
    end

    def treatments_index
      render_json Serializers::Treatments.collection(query(:treatments).treatments)
    end

    def devicestatus_index
      render_json Serializers::Devicestatus.collection(query(:devicestatus).devicestatus)
    end

    def profile_index
      render_json Serializers::Profile.collection(query(:profile).profiles)
    end

    # A single object or null, which is what Nightscout answers and what the
    # therapy-settings import in both clients reads.
    def profile_current
      newest = BasalProfile.where.not(document: nil).order(starts_at: :desc).first
      render_json(newest && Serializers::Profile.document(newest))
    end

    private

    def query(collection) = Query.parse(params, collection: collection)
  end
end
