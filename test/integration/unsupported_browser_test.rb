require "test_helper"

# `allow_browser` answers 406 to a browser too old for the app, and the page it
# answers with has to be able to draw itself under the CSP (SPEC §7.8).
class UnsupportedBrowserTest < ActionDispatch::IntegrationTest
  # Internet Explorer 11: not on anyone's list of modern.
  OLD = { "HTTP_USER_AGENT" => "Mozilla/5.0 (Windows NT 6.1; Trident/7.0; rv:11.0) like Gecko" }.freeze
  MODERN = { "HTTP_USER_AGENT" => "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 " \
                                  "(KHTML, like Gecko) Version/26.0 Safari/605.1.15" }.freeze

  def page = ErrorPages.fetch(:unsupported_browser)

  # A fresh install sends everything to /onboarding first, where the old
  # browser is turned away: follow that, keeping the agent.
  def get_as(headers, path)
    get path, headers: headers.dup
    follow_redirect!(headers: headers.dup) while response.redirect?
  end

  def assert_the_page
    assert_response :not_acceptable
    assert_select "h1.error-page__title", text: page.title
    assert_select "p.error-page__sub", text: page.sub
    assert_select "title", text: "#{page.heading} | Diaberry"
    assert_select "a.error-page__button, a.error-page__link", count: 0, message: "no button and no link on this page"
    assert_select "svg path[clip-path]", 1, "the berry"
  end

  test "the app answers an old browser with the page in the Diaberry look" do
    get_as OLD, new_session_path

    assert_the_page
  end

  test "a page a link opens answers it the same way" do
    get_as OLD, "/i/abcdefghijkmnpqr"

    assert_the_page
  end

  # Rails' own answer is a file with an inline <style>. The policy allows no
  # inline style and no `unsafe-inline`, so it came out unstyled. The look is
  # a stylesheet the page links, which `style-src 'self'` allows.
  test "it draws itself under the policy the app sends: a linked stylesheet, no inline style" do
    get_as OLD, new_session_path

    policy = response.headers["Content-Security-Policy"]
    assert_includes policy, "style-src 'self'"
    assert_no_match(/unsafe-inline/, policy)
    assert_select "style", count: 0
    assert_select "[style]", count: 0
    assert_select "link[rel=stylesheet][href*='error_pages']", 1
    assert_select "link[rel=stylesheet][href*='tokens']", 1
  end

  test "the rules in that stylesheet are the ones every static page carries, and need nothing else" do
    rules = ErrorPages.rules

    assert_no_match(%r{/\*}, rules, "the explanatory comment is not inlined")
    assert rules.start_with?(":root{color-scheme:light;color-scheme:only light}"), "the rules begin where the comment ends"
    flat = ->(css) { css.lines.map(&:strip).join("\n") }
    ErrorPages.files.each do |entry|
      inlined = Nokogiri::HTML5.parse(Rails.root.join("public", entry.file).read).at_css("style").text
      assert_includes flat.(inlined), flat.(rules), entry.file
    end
    assert_no_match(/var\(|@import|url\(|@font-face/, rules, "the static pages cannot reach tokens or fonts")
  end

  test "a modern browser is not turned away" do
    get new_session_path, headers: MODERN

    assert_not_equal 406, response.status
  end
end
