module Beacon
  module Serializers
    # Nightscout's modern auth handshake (SPEC §5.13).
    #
    # A real follower app asks for `/api/v2/authorization/request/<token>`
    # before it will ask for anything else, and a 404 there ends the
    # conversation - it never falls back to `/api/v1` (Zukka, 2026-08-30). So
    # this is not an extra API version; it is the sentence that has to be said
    # before the door already built can be used.
    #
    # The five keys and their meanings are read out of `cgm-remote-monitor`
    # (`lib/authorization/index.js`, `lib/authorization/endpoints.js`), not
    # invented; the reasoning for where Diaberry differs is in
    # `lib/reference/BEACON-DATA.md`.
    module Authorization
      # Nightscout signs its JWT for eight hours, so an app that watches `exp`
      # asks again about that often. Nothing of ours actually expires then -
      # this is when to come back, not when the address stops working.
      LIFETIME = 8.hours

      # Nightscout's own seeded roles, verbatim: `readable` and `admin`
      # (`lib/authorization/storage.js`). A share reads; the upload password
      # opens a door that also writes.
      READ_ONLY = [ "*:*:read" ].freeze
      EVERYTHING = [ "*" ].freeze

      # `permissionGroups` is a list of lists - one list per role the subject
      # holds - and Diaberry's subjects hold exactly one.
      def self.document(token:, subject:, permissions:, now: Time.current)
        {
          "token" => token,
          "sub" => subject,
          "permissionGroups" => [ permissions ],
          "iat" => now.to_i,
          "exp" => (now + LIFETIME).to_i
        }
      end
    end
  end
end
