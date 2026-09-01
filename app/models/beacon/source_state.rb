# The one line under *Where my data comes from*: what is arriving, from what,
# and whether to worry yet (SPEC §8.8.4).
#
# The same three states in both modes, because the question the line answers is
# the same one — is my data getting in? What differs is only the name: in
# Default mode the app that uploads, in Sidecar the fact that we are following
# someone else's instance. The Nightscout address is never part of it: it is a
# credential, and a credential does not belong on a status line.
module Beacon
  module SourceState
    State = Struct.new(:state, :name, :sub_line, :icon_aria, keyword_init: true)

    # Default mode: the AID uploads as it runs, so minutes are the unit and a
    # ten-minute gap is a real one.
    SUB_LINES = {
      ok: nil,
      waiting: "Nothing new for a few minutes. Give it up to 10.",
      none: "No data for more than 10 minutes."
    }.freeze

    # Sidecar: nothing arrives between polls, so the waiting line says the
    # cadence out loud — this is the panel a worried person opens, and a gap
    # is only alarming while nobody has said how often it moves. The last line
    # counts from the light's own red threshold (§7.2), so the two can never
    # tell a person different things.
    SIDECAR_SUB_LINES = {
      ok: nil,
      waiting: "Nothing new since the last check. Diaberry checks every " \
               "#{(Nightscout::Sync::EVERY / 60).to_i} minutes.",
      none: "Nothing new for more than #{(LoopLight::SIDECAR_RED_FROM / 60).to_i} minutes."
    }.freeze

    ICON_ARIA = { ok: "Arriving", waiting: "Waiting", none: "Nothing arriving" }.freeze

    FROM_LIGHT = { green: :ok, amber: :waiting, red: :none, none: :none }.freeze

    # `light:` is injected the way `Importer` takes a client: the reading is
    # what varies, and handing it in is what lets the three states be tested
    # while the light itself is still a stub.
    def self.for(user, light: LoopLight.current)
      state = FROM_LIGHT.fetch(light.state)

      lines = user.default_mode? ? SUB_LINES : SIDECAR_SUB_LINES

      State.new(state: state,
                name: user.default_mode? ? user.aid_label : "Following Nightscout",
                sub_line: refusal(user) || lines[state],
                icon_aria: ICON_ARIA[state])
    end

    # When Nightscout has actually turned us down, say which - "the secret is
    # wrong" tells a person what to do, where "no data for ten minutes" only
    # sends them looking (decided 2026-08-30). Only ever a refusal: a working
    # connection's timestamp is not a status, and the line stays quiet.
    def self.refusal(user)
      return nil if user.default_mode?

      connection = user.nightscout_connection
      return nil if connection.nil? || connection.ok? || connection.status == "unverified"

      connection.status_line
    end
    private_class_method :refusal
  end
end
