module Export
  # One line of a spreadsheet file. Written by hand rather than with the csv
  # gem: Ruby 3.4 no longer ships it, and this is ten lines that a real CSV
  # parser judges in the tests (SPEC §8.8).
  #
  # Two things are done to text and to nothing else. A cell holding a comma, a
  # quote or a line break is quoted, because labels come from an AID or from a
  # note in someone's Nightscout and hold all three. And a cell that begins
  # `=`, `+`, `-`, `@`, a tab or a carriage return gets an apostrophe in front
  # so a spreadsheet shows it rather than running it as a formula (the OWASP
  # rule). Numbers are not text: a negative one is not prefixed.
  module Row
    FORMULA_START = /\A[=+\-@\t\r]/
    NEEDS_QUOTES = /[",\r\n]/

    class << self
      def line(cells) = "#{cells.map { cell(it) }.join(',')}\n"

      private

      def cell(value)
        case value
        when nil then ""
        when true, false, Integer then value.to_s
        when Float then number(value)
        else text(value.to_s)
        end
      end

      # 6.0 reads as 6, and the float noise a sum leaves behind (0.30000000000000004)
      # is gone; four places is finer than any pump delivers.
      def number(value)
        return "" unless value.finite?
        rounded = value.round(4)
        rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
      end

      def text(value)
        value = "'#{value}" if value.match?(FORMULA_START)
        value.match?(NEEDS_QUOTES) ? %("#{value.gsub('"', '""')}") : value
      end
    end
  end
end
