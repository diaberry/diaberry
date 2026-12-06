module Berry
  # A file that cannot be taken in, and the plain reason (SPEC §8.12.5). What
  # comes out of it is for a person: the message is a sentence in
  # `berry.refusals`, and the record type and line number say where, so a file
  # with a problem can be found and looked at. **Never a value from the file**,
  # in the message, the detail or a log: a line of someone's diary is not an
  # error message. `detail` is the name of one of our own columns, from the
  # registry, never the file's own word for anything.
  class Refused < StandardError
    REASONS = %i[not_a_berry newer damaged too_large invalid locked wrong_password cannot_unlock unavailable].freeze

    attr_reader :reason, :type, :line, :detail

    def initialize(reason, type: nil, line: nil, detail: nil)
      raise ArgumentError, "unknown reason" unless REASONS.include?(reason)

      @reason = reason
      @type = type
      @line = line
      @detail = detail
      super(nil)
    end

    # The same refusal, told where it happened. The place is only added where
    # the refusal did not already know it.
    def at(type: nil, line: nil)
      self.class.new(reason, type: @type || type, line: @line || line, detail: detail)
    end

    def message
      I18n.t("berry.refusals.#{reason}", record: type.to_s.tr("_", " "), line: line)
    end

    # For a log or a terminal, where the place matters more than the sentence.
    def where
      [ reason, type && "type=#{type}", line && "line=#{line}", detail && "column=#{detail}" ].compact.join(" ")
    end
  end
end
