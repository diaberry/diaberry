# Two controllers render profile/show: ProfileController, and
# NightscoutConnectionController when a connect attempt has to report an error
# without losing what was typed. They build the page's context from here so it
# cannot drift apart.
module ProfilePage
  extend ActiveSupport::Concern

  private

  def load_profile_page
    @connection ||= Current.user.nightscout_connection || Current.user.build_nightscout_connection
    @backfill = Nightscout::Backfill.progress
    @holdings = holdings
    @library = Tag.ordered.to_a
  end

  # A count and a span, straight from the aggregates — cheap even with years of
  # data, because it never touches the readings table.
  def holdings
    {
      days: DayStat.count,
      readings: DayStat.sum(:readings_count),
      first: DayStat.minimum(:day),
      last: DayStat.maximum(:day)
    }
  end
end
