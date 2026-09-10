require "test_helper"

# The two screens that show "now" keep themselves current while they are open:
# a 60 s Turbo refresh, morphed in place, answered with a 304 whenever nothing
# landed (SPEC §8.2, §8.3, §11.6). Nowhere else polls.
class LiveRefreshTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    @date = Current.today - 1
  end

  def seed_day(date = @date)
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import((0...12).map { |i|
      { measured_at: midnight + (i * 5).minutes, value_mgdl: 120,
        source_uid: "#{date}-#{i}", day: date }
    })
    DayStat.recompute(date, user: @user)
  end

  def assert_live_refresh
    assert_select "meta[name=turbo-refresh-method][content=morph]", 1
    assert_select "meta[name=turbo-refresh-scroll][content=preserve]", 1
    assert_select "[data-controller~=live-refresh]", 1
    assert_select "[data-live-refresh-interval-value='60000']", 1
  end

  # Nothing polling: no timer, and none of the metas that would morph a tick
  # into place. A page can carry the metas without the timer — the profile does,
  # for its own forms (SPEC §8.8) — so the two are asserted apart.
  def assert_no_live_refresh
    assert_select "[data-controller~=live-refresh]", 0
  end

  def assert_no_morph_metas
    assert_select "meta[name=turbo-refresh-method]", 0
    assert_select "meta[name=turbo-refresh-scroll]", 0
  end

  test "the diary refreshes itself every 60 seconds, morphed in place" do
    seed_day

    get diary_path

    assert_response :success
    assert_live_refresh
  end

  test "the day view refreshes itself every 60 seconds, morphed in place" do
    seed_day

    get day_path(@date)

    assert_response :success
    assert_live_refresh
  end

  # One poller per page: while the first import runs the backfill panel is
  # already refreshing the diary every three seconds.
  test "the diary does not poll twice while the first import is running" do
    Rails.cache.write(Nightscout::Backfill::PROGRESS_KEY,
                      { state: "running", days: 7, target: 14 })

    get diary_path

    assert_select ".empty-panel .page-title", text: "Bringing your history across."
    assert_select "[data-controller~=poll]", 1
    assert_no_live_refresh
    assert_no_morph_metas
  end

  test "patterns does not poll" do
    seed_day

    get patterns_path

    assert_response :success
    assert_no_live_refresh
    assert_no_morph_metas
  end

  # No timer here — nothing on this page goes stale on its own. It does carry
  # the morph metas, for its own forms: every section redirects back to this
  # address, and a replaced document put you at the top of a long page each time
  # (SPEC §8.8).
  test "the profile does not poll, but does morph its own refreshes" do
    get profile_path

    assert_response :success
    assert_no_live_refresh
    assert_select "meta[name=turbo-refresh-method][content=morph]", 1
    assert_select "meta[name=turbo-refresh-scroll][content=preserve]", 1
  end

  # The 304 is what a tick lands on when nothing has moved: no render, two
  # indexed one-row queries (SPEC §11.6). The header's loop light carries its
  # own age in minutes into both keys, so a quiet minute still turns one over —
  # the etags are not this feature's to change.
  test "a tick that changes nothing within the minute is answered with a 304" do
    seed_day

    [ diary_path, day_path(@date) ].each do |path|
      get path

      assert_response :success
      etag = response.headers["ETag"]
      assert etag.present?

      get path, headers: { "HTTP_IF_NONE_MATCH" => etag }

      assert_response :not_modified
    end
  end
end
