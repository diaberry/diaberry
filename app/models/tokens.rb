# The design tokens, as one stylesheet. They are authored as seven files — that
# is how the design system ships them and how they are worth reading — but the
# page should not wait on seven requests for 10KB, so `bin/rails tokens:bundle`
# concatenates them and the page links the result.
module Tokens
  ORDER  = %w[fonts colors typography spacing shape motion base].freeze
  SOURCE = Rails.root.join("app/assets/stylesheets/tokens")
  BUNDLE = Rails.root.join("app/assets/stylesheets/tokens.css")

  HEADER = <<~CSS
    /* Built by `bin/rails tokens:bundle` from tokens/*.css — edit those, not
       this one. */
  CSS

  class << self
    def bundled
      body = ORDER.map { SOURCE.join("#{it}.css").read.strip }.join("\n\n")
      # The sources sit in tokens/, so they reach the fonts with `../`. The
      # bundle sits a level up, where that would point outside the load path and
      # Propshaft would leave the url() alone — which is a 404 and a page in
      # whatever font the browser felt like.
      HEADER + body.gsub('url("../', 'url("') + "\n"
    end

    def write! = BUNDLE.write(bundled)

    def stale? = !BUNDLE.exist? || BUNDLE.read != bundled
  end
end
