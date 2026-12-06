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
  # The state is a date in a signed cookie (`backup_notice`), the install
  # banner's mechanism and for its reason: per browser, so a second browser
  # deserves its own card and a cleared jar is nothing to punish, and holding
  # a date and nothing about the person. An unreadable cookie means "show it",
  # never "hide it for good".
  #
  # **The card has a third reason, with a wait of its own.** When backups work
  # but the newest was locked with a classical key, it offers a post-quantum one
  # (`:key`, SPEC §13.3). That is an offer, not a warning, and it must never be
  # able to hide one: closing it sets `key_show_after` and leaves `show_after`
  # alone, so a backup that stops the next day is not silenced by a Close given
  # to the offer. Both come back a week on, and neither goes for good.
  class Notice
    WAIT = 7.days

    attr_reader :show_after, :key_show_after

    # `raw` is whatever came out of the signed cookie: a hash, or nothing at
    # all. `status` is the `Backup::Status`; the controller that only writes the
    # cookie has no use for it and passes none, and a notice with none has
    # nothing to say.
    def self.from_cookie(raw, status = nil)
      state = raw.is_a?(Hash) ? raw.with_indifferent_access : {}
      new(status, show_after: parse_time(state[:show_after]),
                  key_show_after: parse_time(state[:key_show_after]))
    end

    def self.parse_time(value)
      Time.zone.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def initialize(status = nil, show_after: nil, key_show_after: nil)
      @status = status
      @show_after = show_after
      @key_show_after = key_show_after
    end

    # What the card is about: :none (nothing has ever been made), :stale (the
    # last one is old), :key (backups work and the key is the older kind), or
    # nil, which is no card at all.
    def kind = status&.notice_kind

    def key? = kind == :key

    # Each kind waits on its own date: the offer's, or the backups' own.
    def waiting?(now = Time.current)
      after = key? ? key_show_after : show_after
      after.present? && now < after
    end

    def show?(now = Time.current) = !kind.nil? && !waiting?(now)

    # The state to write after a Close: back in a week. `kind` says which card
    # was closed; the controller has no status to ask, and passes what the form
    # sent ("key", or nothing for the backups' own).
    def dismissed(now = Time.current, kind: nil)
      if (kind || self.kind).to_s == "key"
        self.class.new(status, show_after: show_after, key_show_after: now + WAIT)
      else
        self.class.new(status, show_after: now + WAIT, key_show_after: key_show_after)
      end
    end

    # The form's one hidden field: which card the Close belongs to.
    def close_params = key? ? { kind: "key" } : {}

    # `key_show_after` is only written once there is a Close to remember, so a
    # cookie from before the card existed, and one that never closed it, are the
    # same thing.
    def to_cookie
      { show_after: show_after&.iso8601 }.tap { it[:key_show_after] = key_show_after.iso8601 if key_show_after }
    end

    # One card, three reasons. Title and one sub line, nothing more, and no dash
    # in either. The words are in `en.yml` under `backup.notice.<kind>`.
    def title = kind && I18n.t("backup.notice.#{kind}.title")

    def body
      return unless kind

      I18n.t("backup.notice.#{kind}.body", **(kind == :stale ? { when: status.when_words } : {}))
    end

    private

    attr_reader :status
  end
end
