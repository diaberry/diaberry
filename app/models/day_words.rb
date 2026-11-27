# Where a moment falls on the user's own calendar, in the words Profile → About
# uses for it: "this morning", "today", "last night", or "on 25 November" from
# two days back (SPEC §8.8 item 7). One decision, so that the updater's check,
# the failure sentence and the backup line cannot disagree about when something
# happened: all three read it from here. Never says anything about a moment
# that is not there, so callers decide what a missing time means.
module DayWords
  # [phrase, kind]. The kind is :this_morning, :today, :last_night or :on_date,
  # for callers that build a sentence of their own around the same decision
  # ("This morning's update", "The update on 25 November").
  def self.for(time)
    local = time.in_time_zone(Current.zones.zone_at(time))
    date = local.to_date
    if date == Current.today
      local.hour < 12 ? [ "this morning", :this_morning ] : [ "today", :today ]
    elsif date == Current.today - 1
      [ "last night", :last_night ]
    else
      [ "on #{date.strftime('%-d %B')}", :on_date ]
    end
  end
end
