require "test_helper"

# The "this settings list is in beta" notice on the Loop and AndroidAPS sheets
# (SPEC §8.11.9).
class Therapy::BetaNoticeTest < ActiveSupport::TestCase
  def notice_for(app) = Therapy::BetaNotice.new(Therapy::Sheet.create_for(app))

  test "Loop and AndroidAPS sheets carry it, and a Trio sheet never does" do
    assert_predicate notice_for("loop"), :show?
    assert_predicate notice_for("androidaps"), :show?
    assert_not_predicate notice_for("trio"), :show?
  end

  test "it names the app whose list it is about, and says it of the list" do
    assert_includes notice_for("loop").body, "Therapy for Loop is in beta"
    assert_includes notice_for("androidaps").body, "Therapy for AndroidAPS is in beta"
  end

  test "it makes no claim about uploads, testing or what is synced" do
    copy = notice_for("loop").then { [ it.title, it.body, it.tell_us ].join(" ") }

    assert_no_match(/upload|sync|tested|support/i, copy)
  end

  test "tell us goes to the project's issues page" do
    assert_equal Diaberry::ISSUES_URL, notice_for("loop").url
    assert_match %r{\Ahttps://.+/issues\z}, Diaberry::ISSUES_URL
  end

  test "closing it is kept on the sheet, once, and later closes leave the moment alone" do
    sheet = Therapy::Sheet.create_for("loop")
    notice = Therapy::BetaNotice.new(sheet)

    first = Time.utc(2026, 11, 23, 9, 0)
    travel_to(first) { notice.close! }

    assert_equal first, sheet.reload.beta_notice_closed_at
    assert_not_predicate notice, :show?

    travel_to(first + 1.day) { notice.close! }
    assert_equal first, sheet.reload.beta_notice_closed_at
  end

  test "closing it is not an edit to the sheet" do
    sheet = Therapy::Sheet.create_for("androidaps")
    before = sheet.reload.updated_at

    travel(1.hour) { Therapy::BetaNotice.new(sheet).close! }

    assert_equal before, sheet.reload.updated_at
  end

  test "closing on a Trio sheet writes nothing" do
    sheet = Therapy::Sheet.create_for("trio")

    Therapy::BetaNotice.new(sheet).close!

    assert_nil sheet.reload.beta_notice_closed_at
  end

  test "each sheet has its own: closing Loop's leaves AndroidAPS's open" do
    loop_sheet = Therapy::Sheet.create_for("loop")
    aaps = notice_for("androidaps")

    Therapy::BetaNotice.new(loop_sheet).close!

    assert_predicate aaps, :show?
  end
end
