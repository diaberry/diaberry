module Install
  # How often the floating "add Diaberry to your phone" banner is allowed back
  # after it has been dismissed (SPEC §7.5).
  #
  # Asking three times and then never again is the whole policy. The first two
  # X's are "not now" and get a week and a fortnight; the third is "no", and no
  # is permanent. The settings section keeps the install path open either way,
  # so nothing is lost by taking the banner at its word.
  #
  # The state lives in a signed cookie rather than a column, and that is
  # deliberate: the prompt is aimed at the desktop browser looking at it, so a
  # second desktop deserves its own three chances, and a cleared cookie jar is
  # not something to punish anyone for.
  class Banner
    WAITS = [ 7.days, 14.days ].freeze
    ASK_AT_MOST = WAITS.length + 1

    attr_reader :count, :show_after

    # `raw` is whatever came out of the signed cookie: a hash, or nothing at
    # all on a browser that has never seen the banner. Anything unreadable is
    # treated as "never dismissed" — a garbled cookie should not silence a
    # prompt for good.
    def self.from_cookie(raw)
      state = raw.is_a?(Hash) ? raw.with_indifferent_access : {}
      new(count: state[:count].to_i, show_after: parse_time(state[:show_after]))
    end

    def self.parse_time(value)
      Time.zone.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def initialize(count: 0, show_after: nil)
      @count = count.clamp(0, ASK_AT_MOST)
      @show_after = show_after
    end

    def gone_for_good? = count >= ASK_AT_MOST

    def waiting?(now = Time.current) = show_after.present? && now < show_after

    def show?(now = Time.current) = !gone_for_good? && !waiting?(now)

    # The state to write after an X. The last dismissal has no return date
    # because there is no return.
    def dismissed(now = Time.current)
      wait = WAITS[count]
      self.class.new(count: count + 1, show_after: wait && (now + wait))
    end

    def to_cookie
      { count: count, show_after: show_after&.iso8601 }
    end
  end
end
