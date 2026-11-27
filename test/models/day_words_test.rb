require "test_helper"

# The one decision behind "this morning", "today", "last night" and "on 25
# November" (SPEC §8.8 item 7): the updater's check, its failure sentence and
# the backup line all read it from here, so there is only one place for it to
# be wrong. The updater's own tests pin what it prints (the lines are the same
# as before it moved); this holds the decision itself, and the user's own day.
class DayWordsTest < ActiveSupport::TestCase
  teardown { Current.reset }

  test "a moment is named by where it falls on the user's calendar" do
    travel_to Time.utc(2026, 11, 27, 15, 0) do
      {
        "2026-11-27T04:12:00Z" => [ "this morning", :this_morning ],
        "2026-11-27T11:59:59Z" => [ "this morning", :this_morning ],
        "2026-11-27T12:00:00Z" => [ "today", :today ],
        "2026-11-26T04:12:00Z" => [ "last night", :last_night ],
        "2026-11-26T23:30:00Z" => [ "last night", :last_night ],
        "2026-11-25T04:12:00Z" => [ "on 25 November", :on_date ],
        "2026-08-02T04:12:00Z" => [ "on 2 August", :on_date ]
      }.each do |at, words|
        assert_equal words, DayWords.for(Time.zone.parse(at)), at
      end
    end
  end

  test "it follows the user's own day, not the server's" do
    # 23:30 UTC on the 26th is 00:30 on the 27th in Oslo: this morning, there.
    travel_to Time.utc(2026, 11, 27, 9, 0) do
      Current.user = create_user(timezone: "UTC")
      assert_equal "last night", DayWords.for(Time.utc(2026, 11, 26, 23, 30)).first

      Current.user.update!(timezone: "Europe/Oslo")
      assert_equal "this morning", DayWords.for(Time.utc(2026, 11, 26, 23, 30)).first
    end
  end
end
