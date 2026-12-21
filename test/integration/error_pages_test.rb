require "test_helper"

# The pages Diaberry shows when it cannot show a screen (SPEC §7.8): five
# generated files under public/, and the sixth, drawn by a view.
class ErrorPagesTest < ActiveSupport::TestCase
  def document(file) = Nokogiri::HTML5.parse(Rails.root.join("public", file).read)

  # The same shape as the design tokens' drift test: the files are what the
  # task would write, so the look cannot differ between hand-kept copies.
  test "the files under public are what errors:bundle writes" do
    assert_not ErrorPages.stale?, "public/*.html is behind ErrorPages — run bin/rails errors:bundle"
  end

  test "there is a file for every page that is one, and no stock Rails page left behind" do
    assert_equal %w[400.html 404.html 422.html 500.html offline.html], ErrorPages.files.map(&:file).sort
    ErrorPages.files.each { |page| assert Rails.root.join("public", page.file).exist?, page.file }
    assert_not Rails.root.join("public/406-unsupported-browser.html").exist?,
               "the 406 is a view now: a file there would be drawn unstyled under the CSP"
  end

  test "each says its title and its one line, exactly, and wears the berry" do
    ErrorPages.files.each do |page|
      doc = document(page.file)

      assert_equal page.title, doc.at_css("h1").text, page.file
      assert_equal page.sub, doc.at_css("p").text, page.file
      assert_equal "#{page.heading} | Diaberry", doc.at_css("title").text, page.file
      assert doc.at_css("svg path[clip-path]"), "#{page.file} has no berry"
      assert_equal "#6BA076", doc.at_css("svg circle[fill]")["fill"], page.file
    end
  end

  test "each is a complete page in the Diaberry look, light only, kept out of search" do
    ErrorPages.files.each do |page|
      html = Rails.root.join("public", page.file).read
      doc = Nokogiri::HTML5.parse(html)

      assert_match(/\A<!DOCTYPE html>/, html, page.file)
      assert_equal "en", doc.at_css("html")["lang"], page.file
      assert doc.at_css("meta[charset]"), page.file
      assert doc.at_css("meta[name=viewport]"), page.file
      assert_equal "noindex,nofollow", doc.at_css("meta[name=robots]")["content"], page.file
      assert_equal "#FBF8F7", doc.at_css("meta[name=theme-color]")["content"], page.file
      assert_equal "only light", doc.at_css("meta[name=color-scheme]")["content"], page.file
      assert_equal 1, doc.css("style").size, "#{page.file} carries its own CSS"
      assert_includes doc.at_css("style").text, '"Figtree","Helvetica Neue",Helvetica,Arial,sans-serif', page.file
    end
  end

  test "none has a script, a font file, an asset path or an address, bar the 500's one link" do
    ErrorPages.files.each do |page|
      html = Rails.root.join("public", page.file).read

      css = Nokogiri::HTML5.parse(html).at_css("style").text

      assert_no_match(/<script/i, html, page.file)
      assert_no_match(%r{/assets/}, html, page.file)
      assert_no_match(/@font-face|@import|url\(|var\(/, css, page.file)
      assert_no_match(/prefers-color-scheme|animation|transition/, css, page.file)

      addresses = html.scan(%r{https?://[^\s"'<>)]+})
      if page.report
        assert_equal [ Help.report_form_url ], addresses, page.file
      else
        assert_empty addresses, page.file
      end
    end
  end

  test "the actions are the ones the table gives: a button home where there is one, a report link only on the 500" do
    ErrorPages.files.each do |page|
      doc = document(page.file)
      buttons = doc.css("a.error-page__button")
      links = doc.css("a.error-page__link")

      if page.button
        assert_equal [ [ page.button, "/" ] ], buttons.map { [ it.text, it["href"] ] }, page.file
      else
        assert_empty buttons, page.file
      end

      if page.report
        link = links.sole
        assert_equal "Report a problem", link.text
        assert_equal Help.report_form_url, link["href"]
        assert_equal "_blank", link["target"]
        assert_equal %w[noopener noreferrer], link["rel"].split.sort
      else
        assert_empty links, page.file
      end
      assert_equal (page.report ? 1 : 0), doc.css("a").count { it.text == "Report a problem" }, page.file
    end
    assert_equal %w[500.html], ErrorPages.files.select(&:report).map(&:file)
  end

  # Titles end with a period, there is one line under it and never a third (the
  # setup card's rule), and nobody says oops, sorry, yet or soon.
  test "the copy keeps the app's voice" do
    ErrorPages.fetch(:unsupported_browser) # the sixth is part of the table too
    ErrorPages::PAGES.each do |page|
      assert page.title.end_with?("."), page.key
      assert_no_match(/\b(oops|sorry|yet|soon|help|support)\b/i, "#{page.title} #{page.sub}", page.key)
    end
    ErrorPages.files.each do |page|
      body = document(page.file).at_css(".error-page__body")
      assert_equal %w[h1 p], body.element_children.map(&:name).reject { %w[svg a].include?(it) }, page.file
    end
  end

  test "the 422 does not say what it cannot know" do
    # A stale page is only one of the ways a change is refused (a request from
    # an address the server was not told about is another, and no reload fixes
    # it), so the line says the page may be out of date.
    assert_equal "The page may be out of date. Reload it and try again.", ErrorPages::PAGES.find { it.key == :refused }.sub
  end
end
