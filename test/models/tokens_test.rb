require "test_helper"

class TokensTest < ActiveSupport::TestCase
  # The page links the bundle, so a token edited in its own file and not carried
  # across would simply never reach the browser.
  test "the bundled stylesheet is what the token files say" do
    refute Tokens.stale?,
           "tokens.css is behind tokens/*.css — run bin/rails tokens:bundle"
  end

  # One landmark from each file, rather than the whole text: the bundle rewrites
  # the fonts' `../` paths, since it sits a directory above where they do.
  MARKERS = { "fonts" => "--font-mono", "colors" => "--who-plum",
              "typography" => "--type-meta", "spacing" => "--space-12",
              "shape" => "--radius-page", "motion" => "--dur-slow",
              "base" => "::selection" }.freeze

  test "it carries every token file, in the order the variables need" do
    bundled = Tokens.bundled

    assert_equal Tokens::ORDER.sort, MARKERS.keys.sort
    MARKERS.each do |name, marker|
      assert_includes bundled, marker, "#{name}.css is missing from the bundle"
    end
    assert_operator bundled.index("--paper"), :<, bundled.index("--surface-page"),
                    "colors has to define a value before something references it"
  end

  test "the fonts are reachable from where the bundle sits" do
    refute_includes Tokens.bundled, 'url("../',
                    "a path relative to tokens/ resolves outside the load path here"
    assert_includes Tokens.bundled, 'url("figtree-latin.woff2")'
  end
end
