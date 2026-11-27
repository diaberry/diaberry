module Backup
  # The card at the top of Profile that says nightly backups are not on, or
  # have stopped (SPEC §8.8). Whether to say it is `Backup::Status`'s decision
  # (`needs_attention?`: an updater reports to this copy, and the newest archive
  # is missing or older than three days); this class only holds the person's
  # answer to it, and the words.
  #
  # **Close hides it for a week, and then it comes back, until backups work.**
  # It never goes away for good. The install banner gives up after three
  # closes (§7.5) because that prompt is an invitation; this one protects
  # health data, and a person who closes it today and forgets still deserves
  # to hear it next week. When backups are healthy the cookie is simply
  # ignored, and when they break again after a Close the card returns once its
  # week is up, not before.
  #
  # The state is one date in a signed cookie (`backup_notice`), the install
  # banner's mechanism and for its reason: per browser, so a second browser
  # deserves its own card and a cleared jar is nothing to punish, and holding
  # a date and nothing about the person. An unreadable cookie means "show it",
  # never "hide it for good".
  class Notice
    WAIT = 7.days

    attr_reader :show_after

    # `raw` is whatever came out of the signed cookie: a hash, or nothing at
    # all. `status` is the `Backup::Status`; the controller that only writes the
    # cookie has no use for it and passes none, and a notice with none has
    # nothing to say.
    def self.from_cookie(raw, status = nil)
      state = raw.is_a?(Hash) ? raw.with_indifferent_access : {}
      new(status, show_after: parse_time(state[:show_after]))
    end

    def self.parse_time(value)
      Time.zone.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def initialize(status = nil, show_after: nil)
      @status = status
      @show_after = show_after
    end

    def waiting?(now = Time.current) = show_after.present? && now < show_after

    def show?(now = Time.current) = !status.nil? && status.needs_attention? && !waiting?(now)

    # The state to write after a Close: back in a week.
    def dismissed(now = Time.current) = self.class.new(status, show_after: now + WAIT)

    def to_cookie = { show_after: show_after&.iso8601 }

    # Two states, one card: nothing has ever been made, or the last one is old.
    # Title and one sub line, nothing more, and no dash in either.
    def title
      case status&.state
      when :none then "Nightly backups aren't on yet"
      when :stale then "Backups have stopped"
      end
    end

    def body
      case status&.state
      when :none
        "Run diaberry-backup on the server once. It shows a recovery key a single time."
      when :stale
        "The last one was made #{status.when_words}. Run diaberry-backup on the server to see why."
      end
    end

    private

    attr_reader :status
  end
end
