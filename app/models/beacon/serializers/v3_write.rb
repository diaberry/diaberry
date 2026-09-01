module Beacon
  module Serializers
    # The documents only the root v3 door serves (SPEC §5.16).
    #
    # v3 answers in two different shapes and mixing them up fails silently on
    # the phone: **a GET is enveloped in `{status, result}` and a create is
    # bare**. AndroidAPS parses a create response straight into
    # `CreateUpdateResponse`, so an envelope leaves `identifier` null, the
    # record is never marked synced, and it uploads again forever.
    module V3Write
      # The six collections `ApiPermissions.isFull()` demands, and it demands
      # all six: `hasWritePermission` and the "Authorized" line in the AAPS UI
      # both derive from it, so a single missing one turns the whole sync off.
      # `food` and `settings` are a claim Diaberry honours cheaply - AAPS never
      # writes either in master, and `GET food` answers an empty list (§5.16).
      COLLECTIONS = %w[devicestatus entries food profile settings treatments].freeze

      # Nightscout's version, not Diaberry's, and only here. The legacy AAPS v1
      # plugin refuses a server below 15.0.0 outright; NSClientV3 does not
      # enforce it today but surfaces it as `detectedNsVersion`, and a future
      # release gating on it would be a silent stop. The **read** door's
      # `v3/version` keeps answering `Diaberry::VERSION`, which is what
      # GlucoseBar reads (§5.15).
      NIGHTSCOUT_VERSION = "15.0.3".freeze
      API_VERSION = "3.0.3".freeze

      class << self
        # The gate. Every field is present, always: the Kotlin models declare
        # them non-null and Gson will hand Kotlin a null it then trips over.
        def status(now: Time.current)
          {
            "status" => 200,
            "result" => {
              "version" => NIGHTSCOUT_VERSION,
              "apiVersion" => API_VERSION,
              "srvDate" => Serializers.ms(now),
              "storage" => { "storage" => "sqlite", "version" => Diaberry::VERSION },
              "apiPermissions" => COLLECTIONS.index_with("crud")
            }
          }
        end

        # v3's delta sync starts here: one epoch-ms stamp per collection, and
        # zero for a collection with nothing in it. The two Diaberry has no
        # table for are left out - the client defaults them to zero.
        def last_modified(collections) = { "status" => 200, "result" => { "collections" => collections } }

        # A create, answered bare. `identifier` is mandatory in **every** create
        # response, including for a document that mapped to no row: the client
        # stores it as the record's `nightscoutId` and only then advances its
        # cursor, so a missing one is an infinite retry.
        def created(identifier, last_modified)
          { "identifier" => identifier, "isDeduplication" => false, "lastModified" => last_modified }
        end

        # The upsert hit a `source_uid` that was already here, which is exactly
        # what v3 calls deduplication.
        def deduplicated(identifier, last_modified)
          { "identifier" => identifier, "isDeduplication" => true,
            "deduplicatedIdentifier" => identifier, "lastModified" => last_modified }
        end
      end
    end
  end
end
