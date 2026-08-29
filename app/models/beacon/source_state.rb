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

    SUB_LINES = {
      ok: nil,
      waiting: "Nothing new for a few minutes. Give it up to 10.",
      none: "No data for more than 10 minutes."
    }.freeze

    ICON_ARIA = { ok: "Arriving", waiting: "Waiting", none: "Nothing arriving" }.freeze

    FROM_LIGHT = { green: :ok, amber: :waiting, red: :none, none: :none }.freeze

    # `light:` is injected the way `Importer` takes a client: the reading is
    # what varies, and handing it in is what lets the three states be tested
    # while the light itself is still a stub.
    def self.for(user, light: LoopLight.current)
      state = FROM_LIGHT.fetch(light.state)

      State.new(state: state,
                name: user.default_mode? ? user.aid_label : "Following Nightscout",
                sub_line: SUB_LINES[state],
                icon_aria: ICON_ARIA[state])
    end
  end
end
