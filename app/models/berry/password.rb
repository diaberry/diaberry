module Berry
  # The password a backup is locked with (SPEC §8.12.7): the one Diaberry
  # suggests, and what a person's own has to be.
  #
  # **Why the bar is where it is.** A locked backup is a file that leaves the
  # server, to a cloud drive or a stick, so whoever finds it can try passwords
  # on it for as long as they like, and nothing slows them but age's scrypt
  # (about 0.7 s and 256 MiB a guess, which also keeps a graphics card from
  # helping much). A password a person makes up carries roughly two or three
  # bits a character; sixteen of them is around 40 to 50 bits, which that
  # arrangement holds off for a very long time, and twelve is not (about a year
  # of one card). So: **sixteen characters, and no rules about which**. Mixing
  # in capitals and symbols makes a password harder to remember, not harder to
  # guess, and a phrase of four short words clears sixteen.
  #
  # **The suggestion carries 100 bits**: twenty characters from Beacon's
  # alphabet (thirty-two, no `l`, `o`, `0` or `1`, so it can be read off a
  # screen and typed), five bits each, in five groups of four. That is far past
  # any offline attack, which is the point of offering one.
  module Password
    MINIMUM = 16
    MAXIMUM = 256
    # Sixteen of one letter is sixteen characters and nothing else.
    DISTINCT = 8
    GROUPS = 5

    def self.suggest = Array.new(GROUPS) { Beacon::Secret.token(4) }.join("-")

    # What a person typed, as it is locked with. Composed characters, so that
    # an accent typed on a Mac and the same accent typed on a phone are one
    # password: age compares bytes, and the two keyboards send different ones.
    def self.normalise(password) = password.to_s.unicode_normalize(:nfc)

    # nil when it will do, otherwise why not, as a key of `berry.lock.problems`.
    # The confirmation is the second box; the importer has none, and asks only
    # about the password itself.
    def self.problem(password, confirmation = password)
      text = password.to_s
      return :encoding unless text.valid_encoding? && confirmation.to_s.valid_encoding?

      text = normalise(text)
      return :line_break if text.match?(/[\r\n\0]/)
      return :too_short if text.length < MINIMUM
      return :too_long if text.length > MAXIMUM
      return :too_plain if text.chars.uniq.length < DISTINCT
      return :mismatch unless normalise(confirmation) == text

      nil
    end

    def self.message(problem) = I18n.t("berry.lock.problems.#{problem}", minimum: MINIMUM, maximum: MAXIMUM)
  end
end
