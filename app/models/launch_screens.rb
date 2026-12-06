# What an iPhone shows between a tap on the home-screen icon and the first paint
# of the page (SPEC §7.4).
#
# Android builds that moment out of the manifest's colour and icon. iOS reads
# neither: it wants a picture per screen size, named in the page's head by an
# `apple-touch-startup-image` link, and with none it shows a blank screen — black
# on a phone in dark mode — for as long as the server takes to answer. These are
# the pictures: paper, the berry, and the words "Opening Diaberry…" in Figtree.
#
# **They are generated**, the way the error pages and the design tokens are:
# `bin/rails launch:bundle` draws `app/assets/images/launch/*.png` from the
# documents below (one per size), in headless Chrome (the only thing here with the real Figtree
# and no extra tooling), and writes the digest of what it drew from into
# `config/launch_screens.digest`. A pixel is not the same twice across Chrome
# versions, so a test cannot compare the files; it compares the digest of the
# *recipe* — this table, the document and the font — and checks each file is a
# PNG of exactly the size its row says, because iOS ignores a picture that is a
# pixel off.
module LaunchScreens
  # One row per screen iOS tells apart by size, ratio and orientation. `models`
  # is for whoever adds the next one; nothing reads it. Portrait only: a phone
  # that is opened sideways gets the blank screen it always did, which is a
  # smaller loss than twice the files. Nothing older than the iPhone XS and the
  # SE (2nd gen.) is listed, because `allow_browser :modern` turns an older
  # Safari away (SPEC §7.8) and so there is no app for the picture to open.
  Screen = Data.define(:width, :height, :ratio, :models) do
    def pixels = [ width * ratio, height * ratio ]

    # A path Propshaft knows, under app/assets/images.
    def file = "launch/launch-#{pixels.join("x")}.png"

    # iOS picks the link whose query matches its screen exactly. device-width
    # and device-height are the portrait ones whichever way the phone is held.
    def media
      "(device-width: #{width}px) and (device-height: #{height}px) " \
        "and (-webkit-device-pixel-ratio: #{ratio}) and (orientation: portrait)"
    end
  end

  SCREENS = [
    Screen.new(440, 956, 3, "16 Pro Max, 17 Pro Max"),
    Screen.new(430, 932, 3, "14 Pro Max, 15 Plus, 15 Pro Max, 16 Plus"),
    Screen.new(428, 926, 3, "12 Pro Max, 13 Pro Max, 14 Plus"),
    Screen.new(420, 912, 3, "Air"),
    Screen.new(414, 896, 3, "XS Max, 11 Pro Max"),
    Screen.new(414, 896, 2, "XR, 11"),
    Screen.new(402, 874, 3, "16 Pro, 17, 17 Pro"),
    Screen.new(393, 852, 3, "14 Pro, 15, 15 Pro, 16"),
    Screen.new(390, 844, 3, "12, 12 Pro, 13, 13 Pro, 14, 16e"),
    Screen.new(375, 812, 3, "XS, 11 Pro, 12 mini, 13 mini"),
    Screen.new(375, 667, 2, "SE 2nd and 3rd gen.")
  ].freeze

  DIRECTORY = Rails.root.join("app/assets/images/launch")
  DIGEST = Rails.root.join("config/launch_screens.digest")
  FONT = Rails.root.join("app/assets/fonts/figtree-latin.woff2")

  # The words under the berry. The picture is shown for a fraction of a second
  # on a good day and for as long as the server is slow on a bad one, and it is
  # the only thing on the screen then, so it says what is happening.
  WORDS = "Opening Diaberry…".freeze

  PAPER = "#FBF8F7".freeze
  GREEN = "#6BA076".freeze
  INK = "#5F6470".freeze

  # The berry is drawn in CSS pixels, so it is the same size in the hand on every
  # phone, and the ratio only decides how sharp.
  MARK = 72

  class << self
    def screens = SCREENS

    def path(screen) = DIRECTORY.join(File.basename(screen.file))

    # The page a screenshot is taken of. The font travels inside it, so the page
    # reads no file and a font that changes changes the digest.
    #
    # **The page is laid out at the screen's own width, on purpose.** Headless
    # Chrome will not open a window narrower than about 500px, so a phone's
    # 375 to 440 was being laid out 500 wide and then cropped to size: every
    # picture came out the right number of pixels with the berry a third of the
    # way off centre, and a size check cannot tell. `html` is given the screen's
    # width and height, and what lies outside them is never in the picture.
    def document(screen)
      <<~HTML
        <!DOCTYPE html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <style>
              @font-face{font-family:Figtree;font-weight:300 900;src:url(data:font/woff2;base64,#{font_data}) format("woff2")}
              html{width:#{screen.width}px;height:#{screen.height}px;overflow:hidden;background:#{PAPER}}
              body{margin:0;width:100%;height:100%;background:#{PAPER};display:flex;align-items:center;justify-content:center;font-family:Figtree,sans-serif}
              /* A little above the middle: the eye reads the middle of an empty screen low. */
              main{display:flex;flex-direction:column;align-items:center;gap:18px;transform:translateY(-4vh)}
              p{margin:0;font-size:17px;font-weight:500;color:#{INK}}
            </style>
          </head>
          <body>
            <main>
              #{berry}
              <p>#{WORDS}</p>
            </main>
          </body>
        </html>
      HTML
    end

    # What the pictures are made from: every screen's size, ratio and document.
    # When it moves, `launch:bundle` has to run.
    def recipe_digest
      Digest::SHA256.hexdigest(SCREENS.map { [ it.width, it.height, it.ratio, document(it) ].join("|") }.join("\n"))
    end

    def stale? = !DIGEST.exist? || DIGEST.read.strip != recipe_digest

    def write_digest! = DIGEST.write("#{recipe_digest}\n")

    # [width, height] in pixels, read from the PNG header (an 8-byte signature,
    # then the IHDR chunk's length and name, then the two sizes), or nil when the
    # file is not a PNG.
    def png_size(path)
      header = path.binread(24)
      return unless header&.start_with?("\x89PNG\r\n\x1A\n".b) && header[12, 4] == "IHDR"

      header[16, 8].unpack("N2")
    end

    private

    def font_data = @font_data ||= Base64.strict_encode64(FONT.binread)

    # The mark in the error pages and `shared/_berry`, in the colours they
    # resolve to: a screenshot has no tokens to look them up in.
    def berry
      <<~SVG.strip
        <svg width="#{MARK}" height="#{MARK}" viewBox="0 0 36 36" fill="none">
                <clipPath id="berry-clip"><circle cx="18" cy="18" r="14"/></clipPath>
                <circle cx="18" cy="18" r="14" fill="#{GREEN}"/>
                <path clip-path="url(#berry-clip)" d="M 23.4 9.4 L 26.3 16.6 L 34.1 17.1 L 28.1 22.1 L 30.0 29.7 L 23.4 25.5 L 16.8 29.7 L 18.7 22.1 L 12.7 17.1 L 20.5 16.6 Z"
                      fill="#{PAPER}" stroke="#{PAPER}" stroke-width="2.2" stroke-linejoin="round"/>
              </svg>
      SVG
    end
  end
end
