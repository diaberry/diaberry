# One devicestatus document from the loop, kept whole (SPEC §3.14).
#
# Nothing in Diaberry reads this table. Everything the diary needs is already
# distilled into `on_board_samples` (SPEC §3.6b), which is bounded by day and
# indexed for it; this exists so the read door can hand a follower app the
# loop's own document - its predictions, its reasons, its battery - which is
# shaped by the AID and not by us.
#
# So it is a ring buffer rather than a table: two hours and six hundred rows,
# pruned on every write. A follower asks about the last cycle or two; nothing
# asks about last Tuesday.
class DeviceStatusDocument < ApplicationRecord
  encrypts :document
  serialize :document, coder: JSON

  scope :newest_first, -> { order(recorded_at: :desc) }
end
