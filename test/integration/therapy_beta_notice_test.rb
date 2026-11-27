require "test_helper"

# "Can't find a setting that's on your phone?" — the Loop and AndroidAPS
# notice that the settings list is in beta (SPEC §8.11.9).
class TherapyBetaNoticeTest < ActionDispatch::IntegrationTest
  def sign_in_running(app)
    @user = create_user_with_passkey(aid_app: app)
    Current.user = @user
    sign_in_with_passkey
    @user
  end

  # ---- who sees it ----------------------------------------------------

  test "a Loop user's first visit shows it under the start box, cool grey, with the tag" do
    sign_in_running("loop")

    get therapy_path

    assert_response :success
    assert_select ".th-start + .th-beta.th-beta--fresh" do
      assert_select ".th-beta__tag", text: "Beta"
      assert_select ".th-beta__title", text: "Can't find a setting that's on your phone?"
      assert_select ".th-beta__body", text: /Therapy for Loop is in beta/
    end
  end

  test "an AndroidAPS user's names AndroidAPS" do
    sign_in_running("androidaps")

    get therapy_path

    assert_select ".th-beta__body", text: /Therapy for AndroidAPS is in beta/
  end

  test "a Trio user never sees it" do
    sign_in_running("trio")

    get therapy_path

    assert_response :success
    assert_select ".th-beta", count: 0
    assert_select ".card__body", text: /in beta/, count: 0
  end

  # ---- what it says and where it goes ----------------------------------

  test "Tell us goes to the issues page in a new tab and Turbo leaves it alone" do
    sign_in_running("loop")

    get therapy_path

    assert_select "a.pill[href=?][target=_blank][data-turbo=false]",
                  Diaberry::ISSUES_URL, text: "Tell us what's missing"
  end

  test "Tell us does not tell GitHub where this instance lives" do
    sign_in_running("loop")

    get therapy_path

    # Rails sends strict-origin-when-cross-origin, so without `noreferrer` the
    # click would carry this server's address to the other site.
    assert_select "a[href=?][rel~=noopener][rel~=noreferrer]", Diaberry::ISSUES_URL
  end

  test "it is not printed" do
    sign_in_running("loop")

    get therapy_path

    assert_select ".th-beta[data-print=hide]"
  end

  # ---- it stays until it is closed ---------------------------------------

  test "reloading does not take it away" do
    sign_in_running("loop")

    2.times do
      get therapy_path
      assert_select ".th-beta", count: 1
    end
    assert_nil Therapy::Sheet.sole.beta_notice_closed_at
  end

  test "an open section does not take it away" do
    sign_in_running("loop")

    get therapy_path(section: "therapy")

    assert_select ".th-beta", count: 1
  end

  test "Close takes it away for good and the sheet remembers when" do
    sign_in_running("loop")
    get therapy_path
    assert_select ".th-beta form[action^=?]", therapy_beta_notice_path do
      assert_select "input[name=_method][value=delete]"
      assert_select "button.th-beta__close", text: "Close"
    end

    closed_at = Time.current.change(usec: 0) + 1.hour
    travel_to(closed_at) { delete therapy_beta_notice_path }

    assert_response :see_other
    follow_redirect!
    assert_select ".th-beta", count: 0
    assert_equal closed_at, Therapy::Sheet.sole.beta_notice_closed_at
  end

  test "Close sends the reader back to the section they had open" do
    sign_in_running("loop")
    back = therapy_url(section: "therapy")

    delete therapy_beta_notice_path, headers: { "HTTP_REFERER" => back }

    assert_redirected_to back
  end

  test "Close does not send the reader anywhere off the site" do
    sign_in_running("loop")

    delete therapy_beta_notice_path, headers: { "HTTP_REFERER" => "https://example.org/elsewhere" }

    assert_response :see_other
    assert_match %r{/therapy}, response.location
    assert_no_match(/example\.org/, response.location)
  end

  test "pressing Close twice is the same as once" do
    sign_in_running("loop")

    first = Time.current.change(usec: 0) + 1.hour
    travel_to(first) { delete therapy_beta_notice_path }
    travel_to(first + 1.day) { delete therapy_beta_notice_path }

    assert_equal first, Therapy::Sheet.sole.beta_notice_closed_at
  end

  # ---- the two looks -----------------------------------------------------

  test "once tracking has started it is the plain warm box with no tag, under the intro line" do
    sign_in_running("loop")
    Therapy::Sheet.current.update!(started_on: Current.today)

    get therapy_path

    assert_select ".th-intro + .th-beta" do
      assert_select ".th-beta__tag", count: 0
    end
    assert_select ".th-beta--fresh", count: 0
    assert_select ".th-start", count: 0
  end

  # ---- one sheet per app -------------------------------------------------

  test "switching app brings the new app's own notice, whatever was closed before" do
    sign_in_running("loop")
    delete therapy_beta_notice_path
    @user.update!(aid_app: "androidaps")

    get therapy_path

    assert_select ".th-beta__body", text: /Therapy for AndroidAPS is in beta/

    @user.update!(aid_app: "loop")
    get therapy_path
    assert_select ".th-beta", count: 0, message: "and Loop's, closed, stays closed"
  end

  test "a Sidecar user has nothing to close, and nothing is made" do
    sign_in_running(nil)

    delete therapy_beta_notice_path

    assert_redirected_to diary_path(length: 14)
    assert_equal 0, Therapy::Sheet.count
  end

  # ---- backups -----------------------------------------------------------

  test "a closed notice travels in the backup, so a restore does not show it again" do
    sign_in_running("loop")
    get therapy_path
    closed_at = Time.current.change(usec: 0) + 1.hour
    travel_to(closed_at) { delete therapy_beta_notice_path }

    sheet = berry_records("therapy_sheet").sole

    assert_equal closed_at, Time.iso8601(sheet["beta_notice_closed_at"])
  end
end
