require "test_helper"

class AssetPipelineTest < ActionDispatch::IntegrationTest
  # A url() Propshaft cannot resolve is left in the stylesheet untouched and
  # 404s at runtime without a word: the browser quietly falls back. That is how
  # the vendored Figtree went missing — tokens/fonts.css asked for
  # "figtree-latin.woff2", which resolves against the stylesheet's own
  # directory, so Propshaft looked for tokens/figtree-latin.woff2.
  test "every url() in the stylesheets points at a digested asset" do
    assets = Rails.application.assets
    stylesheets = assets.load_path.assets.select { it.logical_path.to_s.end_with?(".css") }

    assert_operator stylesheets.length, :>=, 4, "the token files and app.css at least"

    stylesheets.each do |asset|
      urls = assets.compilers.compile(asset).scan(/url\(\s*["']?([^"')]+)["']?\s*\)/).flatten
      urls.each do |url|
        next if url.start_with?("data:", "#")
        assert_match %r{\A/assets/}, url,
                     "#{asset.logical_path} asks for #{url}, which Propshaft left alone"
      end
    end
  end

  test "the vendored fonts are served, digested and as fonts" do
    %w[figtree-latin.woff2 figtree-latin-ext.woff2
       figtree-italic-latin.woff2 figtree-italic-latin-ext.woff2].each do |name|
      asset = Rails.application.assets.load_path.find(name)
      assert asset, "#{name} should be on the asset load path"

      get "/assets/#{asset.digested_path}"

      assert_response :success
      assert_equal "font/woff2", response.media_type
    end
  end

  # Every face the stylesheet declares has to be one of the files that exist,
  # or that face silently renders in something else.
  test "each @font-face in the token file resolves" do
    assets = Rails.application.assets
    css = assets.compilers.compile(assets.load_path.find("tokens/fonts.css"))

    faces = css.scan(/@font-face\s*\{[^}]+\}/m)
    assert_equal 4, faces.length

    faces.each do |face|
      url = face[/url\(\s*["']?([^"')]+)/, 1]
      assert url, "a @font-face with no src: #{face[0, 60]}"
      get url
      assert_response :success
    end
  end
end
