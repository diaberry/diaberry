module Export
  # A label as it is written in the spreadsheets: plain text. Loop's presets
  # carry a picture in the name (SPEC §5.6), and a picture is not something a
  # spreadsheet, a script or a clinic's software should have to guess an
  # encoding for; the words stay ("Sleep"), the picture goes. Only the export
  # does this: the app keeps the name as the AID sent it.
  #
  # A whole picture goes, with what makes it one: the joiner and the variation
  # selector, a skin tone, a flag's pair of letters, a keycap. The joiner is
  # taken only between two pictures, because other scripts use the same
  # character inside words and must keep it. Accents, other alphabets, digits,
  # (c), (R), TM and arrows are not pictures and are left alone.
  module Label
    NOT_A_PICTURE = "\\u00A9\\u00AE\\u203C\\u2049\\u2122\\u2139\\u2190-\\u21FF".freeze

    PICTURE = /
      (?: (?![#{NOT_A_PICTURE}]) \p{Extended_Pictographic} | \p{Emoji_Presentation} )
      (?: [\u{FE0F}\u{1F3FB}-\u{1F3FF}\u{E0020}-\u{E007F}] | \u{200D} \p{Extended_Pictographic} )*
      | \p{Regional_Indicator}{2}
      | [0-9#*] \u{FE0F}? \u{20E3}
    /x

    # Text with no picture in it comes back as it is, spaces and all: the
    # tidying below is for the gap a picture leaves, not for every label.
    def self.plain(text)
      return text if text.nil? || !text.match?(PICTURE)
      text.gsub(PICTURE, "").gsub(/[ \t]{2,}/, " ").strip
    end
  end
end
