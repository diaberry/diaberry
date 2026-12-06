# The pictures an iPhone shows while a home-screen Diaberry is opening are drawn
# from a document per size, in headless Chrome (SPEC §7.4). Run this after editing
# `LaunchScreens` — its screen table, its document or the font — and commit the
# pictures with the digest it writes: a test fails if the digest is behind.
#
# Chrome is found in the usual places, or named: CHROME="/path/to/chrome".
require "open3"
require "tmpdir"

namespace :launch do
  desc "Draw app/assets/images/launch/*.png from LaunchScreens (needs Chrome; CHROME=path to name it)"
  task bundle: :environment do
    chrome = [
      ENV["CHROME"].presence,
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
      *Dir[File.expand_path("~/.cache/selenium/chrome/*/*/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")],
      *%w[google-chrome google-chrome-stable chromium chromium-browser].filter_map { |name|
        ENV["PATH"].to_s.split(File::PATH_SEPARATOR).map { File.join(it, name) }.find { File.executable?(it) }
      }
    ].compact.find { File.executable?(it) } or abort "No Chrome found. Install it, or say where it is: CHROME=/path/to/chrome bin/rails launch:bundle"

    FileUtils.mkdir_p(LaunchScreens::DIRECTORY)
    Dir.mktmpdir("diaberry-launch") do |work|
      LaunchScreens.screens.each do |screen|
        target = LaunchScreens.path(screen)
        page = File.join(work, "launch-#{screen.pixels.join("x")}.html")
        File.write(page, LaunchScreens.document(screen))
        # A throwaway profile, so a Chrome that is already open is left alone
        # and does not take the request for its own.
        _, status = Open3.capture2e(
          chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run",
          "--user-data-dir=#{File.join(work, "profile-#{screen.width}-#{screen.ratio}")}",
          "--force-device-scale-factor=#{screen.ratio}",
          "--window-size=#{screen.width},#{screen.height}",
          "--screenshot=#{target}", "file://#{page}"
        )
        abort "Chrome failed for #{screen.file}" unless status.success? && target.exist?

        # iOS ignores a picture that is a pixel off, and some Chromes leave a
        # strip of their own window at the bottom. Say so rather than ship it.
        size = LaunchScreens.png_size(target)
        abort "#{screen.file} came out #{size&.join("x") || "not a PNG"}, not #{screen.pixels.join("x")}" unless size == screen.pixels

        puts "wrote #{target.relative_path_from(Rails.root)} (#{size.join("x")}, #{target.size} bytes)"
      end
    end

    LaunchScreens.write_digest!
    puts "wrote #{LaunchScreens::DIGEST.relative_path_from(Rails.root)}"
  end
end
