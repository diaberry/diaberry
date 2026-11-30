require "test_helper"

# The two links out of Profile → About (SPEC §8.8 item 7). What leaves the
# server in them is the version string and a screen name, and nothing else.
class HelpTest < ActiveSupport::TestCase
  Status = Struct.new(:edition)

  def query_of(url) = Rack::Utils.parse_query(URI.parse(url).query)

  test "the handbook address is the one constant" do
    assert_equal Diaberry::DOCS_URL, Help.docs_url
    assert_equal "https", URI.parse(Help.docs_url).scheme
    assert_equal "https://diaberry.org/handbook", Help.docs_url
  end

  test "the report form is on the repository's issues, over https" do
    uri = URI.parse(Help.report_url(screen: "Profile", status: Status.new("Stable version")))

    assert_equal "https", uri.scheme
    assert_equal URI.parse(Diaberry::ISSUES_URL).host, uri.host
    assert_equal "#{URI.parse(Diaberry::ISSUES_URL).path}/new", uri.path
  end

  test "the form is told the version and the screen, and nothing else can be added" do
    url = Help.report_url(screen: "Profile", status: Status.new("Stable version"))

    assert_equal %w[screen template version], query_of(url).keys.sort
    assert_equal "bug_report.yml", query_of(url)["template"]
    assert_equal "Profile", query_of(url)["screen"]
    assert_raises(ArgumentError) { Help.report_url(screen: "Profile", host: "diaberry.example") }
    assert_raises(ArgumentError) { Help.report_url(origin: "https://diaberry.example") }
  end

  test "the version is exactly what About prints" do
    status = Status.new("Edge version")

    assert_equal "Edge version #{Diaberry::VERSION}", query_of(Help.report_url(status: status))["version"]
    # And by default it is the status About itself reads.
    about = Updater::Status.read
    assert_equal "#{about.edition} #{Diaberry::VERSION}", query_of(Help.report_url)["version"]
  end

  test "no screen means no screen parameter" do
    assert_equal %w[template version], query_of(Help.report_url(status: Status.new("Dev version"))).keys.sort
  end

  test "the form with nothing filled in names only its template" do
    assert_equal({ "template" => "bug_report.yml" }, query_of(Help.report_form_url))
  end

  test "values are escaped, so one cannot add a parameter of its own" do
    url = Help.report_url(screen: "Profile&labels=bug #x", status: Status.new("Stable version"))

    assert_equal %w[screen template version], query_of(url).keys.sort
    assert_equal "Profile&labels=bug #x", query_of(url)["screen"]
    assert_no_match(/ |#/, url)
  end

  # GitHub reads a field's id as the name of its query parameter, so the form is
  # half of this contract. It cannot be opened from here, but the half that is
  # in this repository can be held to it (.github/ISSUE_TEMPLATE/bug_report.yml).
  test "the issue form has a field for every parameter it is prefilled with" do
    form = YAML.load_file(Rails.root.join(".github/ISSUE_TEMPLATE", Help::REPORT_TEMPLATE))
    ids = form["body"].filter_map { it["id"] }

    assert_equal "Report a problem", form["name"]
    assert_includes ids, "version"
    assert_includes ids, "screen"
    assert_not form.key?("labels"), "a label the repository lacks can make GitHub refuse the form"
    assert_equal({ "blank_issues_enabled" => true },
                 YAML.load_file(Rails.root.join(".github/ISSUE_TEMPLATE/config.yml")).slice("blank_issues_enabled"))
  end

  test "nothing in either address names this instance" do
    host = URI.parse(Diaberry.origin).host

    [ Help.report_url(screen: "Profile"), Help.report_form_url, Help.docs_url ].each do |url|
      assert_not_includes url, host
    end
  end
end
