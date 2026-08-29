# How long ago the loop last said anything, as one of three colours (SPEC §7.2).
#
# Computed on read rather than stored: the answer changes with the clock, not
# with a write, and a stored freshness would be stale by definition.
#
# Phase 1 stub. The real reading comes from the newest devicestatus document,
# with the newest glucose reading as the fallback for a loop that uploads no
# devicestatus; neither table is served by the two doors yet, so until then the
# honest answer is that nothing is arriving.
module Beacon
  module LoopLight
    # Green under 6 minutes, amber from 6, red from 10.
    AMBER_AFTER = 6.minutes
    RED_AFTER = 10.minutes

    Reading = Struct.new(:state, :since, keyword_init: true)

    def self.current = Reading.new(state: :red, since: nil)
  end
end
