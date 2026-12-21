# The pages Diaberry shows when it cannot show a screen (SPEC §7.8): the five
# plain files under public/ that the exceptions app and the service worker
# serve, and the sixth, the unsupported-browser page, which a controller draws
# from the same rows.
#
# **They are generated**, the way the design tokens are (`Tokens`, SPEC §7.1):
# `bin/rails errors:bundle` writes `public/{400,404,422,500,offline}.html` from
# the rows below, one partial (`errors/_page`) and one stylesheet
# (`error_pages.css`), and a test fails when the files and their sources drift.
# Five hand-kept copies of one look is how they came to be five different looks,
# and the repository's address is written once, in `Diaberry::ISSUES_URL`.
#
# **Each file is complete in itself**: inline `<style>`, no script, no font file,
# no request. A file under public/ is served for a year in production and may
# be answered by a proxy or the service worker with the app down, so it cannot
# lean on `/assets/…`, whose names change with every edit. The font stack names
# Figtree first and so shows it only where it is installed (SPEC §7.8).
module ErrorPages
  # `button` is the label of the one green button, which always goes home, or
  # nil for none. `report` is whether the page carries the link to the issue
  # form. `file` is the page's name under public/, or nil for the one that is a
  # view.
  Page = Data.define(:key, :file, :title, :sub, :button, :report) do
    # The tab's title: the sentence without its full stop.
    def heading = title.delete_suffix(".")
  end

  HOME = "Back to your diary".freeze
  REPORT = "Report a problem".freeze

  PAGES = [
    Page.new(:server_error, "500.html", "Something went wrong.",
             "Diaberry ran into a problem. Try again in a moment.", HOME, true),
    Page.new(:not_found, "404.html", "That page isn't here.",
             "The address may be mistyped, or the page has moved.", HOME, false),
    Page.new(:refused, "422.html", "That change was refused.",
             "The page may be out of date. Reload it and try again.", HOME, false),
    Page.new(:bad_request, "400.html", "That request didn't make sense.",
             "Go back and try again.", HOME, false),
    Page.new(:unsupported_browser, nil, "This browser is too old.",
             "Diaberry needs a recent Safari, Chrome, Firefox or Edge.", nil, false),
    Page.new(:offline, "offline.html", "No connection.",
             "Diaberry needs a connection to your server. Try again in a moment.", nil, false)
  ].freeze

  ANNOTATION = /<!-- (?:BEGIN|END) [^>]*?-->\n?/m

  STYLESHEET = Rails.root.join("app/assets/stylesheets/error_pages.css")
  DIRECTORY = Rails.root.join("public")

  class << self
    def fetch(key) = PAGES.find { it.key == key } || raise(KeyError, "no error page #{key.inspect}")

    # The ones that are files: everything but the page a controller draws.
    def files = PAGES.select(&:file)

    # The stylesheet's rules, without the comment that explains them: that is
    # for whoever edits the file, and five pages would each carry it.
    def rules = STYLESHEET.read.sub(%r{\A\s*/\*.*?\*/}m, "").strip

    # What each file should say, by name.
    def bundled = files.to_h { [ it.file, document(it) ] }

    def write!
      bundled.each { |file, html| DIRECTORY.join(file).write(html) }
    end

    def stale?
      bundled.any? do |file, html|
        path = DIRECTORY.join(file)
        !path.exist? || path.read != html
      end
    end

    private

    def document(page)
      <<~HTML
        <!DOCTYPE html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <meta name="robots" content="noindex,nofollow">
            <meta name="theme-color" content="#FBF8F7">
            <meta name="color-scheme" content="only light">
            <title>#{ERB::Util.html_escape(page.heading)} | Diaberry</title>
            <style>
        #{indent(rules, 3)}
            </style>
          </head>
          <body>
        #{indent(body(page).strip, 2)}
          </body>
        </html>
      HTML
    end

    # The same partial the unsupported-browser view draws, so the markup is
    # written once. Development wraps every rendered view in a comment naming
    # its file, and a file written there must read like one written anywhere.
    def body(page)
      ApplicationController.render(partial: "errors/page", locals: { page: page }).gsub(ANNOTATION, "")
    end

    def indent(text, levels) = text.gsub(/^(?=.)/, "  " * levels)
  end
end
