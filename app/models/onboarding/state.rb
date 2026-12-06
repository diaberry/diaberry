module Onboarding
  # Everything the wizard has collected so far, held in the session until the
  # last step creates the account in one transaction (SPEC §8.1).
  class State
    SESSION_KEY = "onboarding".freeze

    # Seventeen steps; a person sees eleven to fifteen of them, depending on the
    # path they take (SPEC §8.1). `berry` is the one that is not on anybody's
    # path until they ask for it from the welcome screen: it is where a backup
    # file is chosen, and with one staged it stands in for the eight steps that
    # ask what the file already says.
    STEPS = %w[welcome berry intro treatment mdi aid connect nsq import
               name photo dob diagnosed units target account setup].freeze

    # What a staged file answers for the person, and so what is not asked again:
    # the history import too, because the file is the history (SPEC §8.1).
    # Never the treatment, the app or the connection: those describe this
    # server's doors and not the diary, and a file never fills them in (B7).
    ANSWERED_BY_A_BACKUP = %w[intro nsq import name photo dob diagnosed units target].freeze

    # The steps that carry a question; the progress ring counts these.
    FIRST_QUESTION = "treatment".freeze

    # How far back the history import may reach. Default's import step offers
    # all four; Sidecar's connect step offers no "none", because a Nightscout
    # that will be read every five minutes is not one to start fresh from.
    IMPORT_RANGES = %w[2w 3m all none].freeze
    SIDECAR_RANGES = %w[2w 3m all].freeze

    ATTRIBUTES = %i[
      treatment aid_app source_mode upload_credential_id ns_used import_range
      name photo_signed_id dob_day dob_month dob_year dx_day dx_month dx_year
      units clock low_mgdl high_mgdl nightscout_url nightscout_secret nightscout_auth_kind
      nightscout_status nightscout_empty nightscout_timezone timezone webauthn_id
      home_zone home_city berry_signed_id berry_summary berry_locked_id
    ].freeze

    attr_accessor(*ATTRIBUTES)

    def self.load(session)
      new(session[SESSION_KEY] || {})
    end

    def self.clear(session) = session.delete(SESSION_KEY)

    def initialize(attributes = {})
      attributes = attributes.symbolize_keys
      ATTRIBUTES.each { |key| public_send(:"#{key}=", attributes[key]) }
      self.units ||= Glucose::Units::MMOL
      self.low_mgdl ||= 70.0
      self.high_mgdl ||= 180.0
      self.webauthn_id ||= WebAuthn.generate_user_id
    end

    def save(session)
      session[SESSION_KEY] = to_h
      self
    end

    def to_h = ATTRIBUTES.index_with { public_send(it) }.stringify_keys

    # ---- derived -----------------------------------------------------------

    def date_of_birth
      return nil if [ dob_day, dob_month, dob_year ].any?(&:blank?)
      Date.new(dob_year.to_i, dob_month.to_i, dob_day.to_i)
    rescue Date::Error
      nil
    end

    def date_of_birth_given? = [ dob_day, dob_month, dob_year ].any?(&:present?)

    def diagnosed_on
      return nil if [ dx_day, dx_month, dx_year ].any?(&:blank?)
      Date.new(dx_year.to_i, dx_month.to_i, dx_day.to_i)
    rescue Date::Error
      nil
    end

    def diagnosed_given? = [ dx_day, dx_month, dx_year ].any?(&:present?)

    def default_mode? = source_mode == "default"

    # The clock button shown pressed, and the clock the account is created
    # with — one method, so the two cannot disagree. A press is stored; until
    # there is one it is the guess from the timezone the name step posted, or
    # Nightscout's on a path that has only that (SPEC §8.1, §4.9).
    def clock_choice
      clock.presence_in(Clock::ALL) || Clock.guess(timezone.presence || nightscout_timezone)
    end

    # ---- which clock is home (SPEC §8.1) ------------------------------------
    #
    # `timezone` is what the browser posts, from the name step and again from
    # the Create button; `home_zone` is what the units screen stored when it was
    # answered. Once there is one, a later post of the browser's zone never
    # overrides it — the same trap the clock guess had with the same button.

    def phone_zone = real_zone(timezone)
    def nightscout_zone = real_zone(nightscout_timezone)

    # The zone the line shows: the one chosen, else the phone's, else the
    # Nightscout's, else UTC.
    def zone_shown = real_zone(home_zone) || phone_zone || nightscout_zone || "UTC"

    # Phone and Nightscout on different clocks, and nobody has said which is
    # home yet: the line becomes a question. Compared by offset now, so Oslo
    # and Berlin are not a disagreement.
    def zones_disagree?
      return false if real_zone(home_zone) || phone_zone.nil? || nightscout_zone.nil?
      now = Time.current
      now.in_time_zone(phone_zone).utc_offset != now.in_time_zone(nightscout_zone).utc_offset
    end

    def pens? = treatment == "mdi"

    # The app the connect step is allowed to name. One on `UNSUPPORTED_APPS` is
    # still *remembered* — the aid step's infobox says which one you tapped, and
    # the account records what you told us you use — but it is not an app we can
    # tell anyone how to point at Diaberry. Naming it there contradicts the card
    # that greyed it two steps earlier: "Connect AndroidAPS." under instructions
    # for an app we had just refused (reached from the Nightscout step; §8.1
    # item 5).
    # (A body, not `def x = y unless z`: the modifier would guard the *method
    # definition* rather than the value, and run at class level.)
    def connectable_aid_app
      aid_app unless UNSUPPORTED_APPS.include?(aid_app)
    end

    def aid_label = User::AID_LABELS[connectable_aid_app]

    # The name to put inside a sentence, the way `User#aid_name` does.
    def aid_name = aid_label || "your AID app"



    def mgdl? = Glucose::Units.mgdl?(units)

    def nightscout_host
      return nil if nightscout_url.blank?
      nightscout_url.to_s.sub(%r{\Ahttps?://}, "").sub(%r{/+\z}, "")
    end

    def ready_to_create? = name.present?

    def photo
      return nil if photo_signed_id.blank?
      ActiveStorage::Blob.find_signed(photo_signed_id)
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
    end

    # ---- a backup file, chosen on the welcome screen's link (SPEC §8.12.5) -----
    #
    # Held as a signed id and a small summary, never the file or a list of
    # anything: this is a cookie (T10). The summary is what `Berry::Check` made.

    def berry_staged? = berry_signed_id.present? && berry_summary.is_a?(Hash)

    def berry_blob
      return nil if berry_signed_id.blank?
      ActiveStorage::Blob.find_signed(berry_signed_id)
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
    end

    def berry = (Berry::Summary.from_h(berry_summary) if berry_staged?)

    # A locked backup has been chosen and not yet opened (SPEC §8.12.7): the
    # file is kept as it came, which nobody can read, and the step asks for its
    # password. Nothing of what it holds is known, so none of the wizard's
    # answers are filled in until it is opened.
    def berry_locked? = berry_locked_id.present?

    def berry_locked_blob
      return nil if berry_locked_id.blank?
      ActiveStorage::Blob.find_signed(berry_locked_id)
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
    end

    # A second choice replaces the first, so a locked file chosen lets an earlier
    # one go, answers and all.
    def stage_locked_berry(blob)
      forget_berry!
      self.berry_locked_id = blob.signed_id
    end

    # The file's answers become this wizard's, so `Completion` makes the account
    # from them unchanged and nothing in the file is asked a second time. Not
    # the app, the mode or the connection (B7).
    def stage_berry(blob, summary)
      berry_locked_blob&.purge_later
      self.berry_locked_id = nil
      self.berry_signed_id = blob.signed_id
      self.berry_summary = summary.to_h
      profile = summary.profile

      self.name = profile["name"]
      self.dob_year, self.dob_month, self.dob_day = date_parts(profile["date_of_birth"])
      self.dx_year, self.dx_month, self.dx_day = date_parts(profile["diagnosed_on"])
      self.units = profile["units"]
      self.clock = profile["clock"]
      self.low_mgdl = profile["low_mgdl"]
      self.high_mgdl = profile["high_mgdl"]

      # The home wins over the browser's zone, as the units screen's answer does.
      self.home_zone = profile["timezone"]
      named = summary.home if summary.home && summary.home["zone"] == profile["timezone"]
      self.home_city = Zones::Places.city_for(profile["timezone"], named&.fetch("city"))
    end

    # Nothing of the file is kept, the answers it gave included: what the wizard
    # is left with is what a person who never chose one would have.
    def forget_berry!
      berry_blob&.purge_later
      berry_locked_blob&.purge_later
      self.berry_signed_id = self.berry_summary = self.berry_locked_id = nil
      self.name = self.dob_year = self.dob_month = self.dob_day = nil
      self.dx_year = self.dx_month = self.dx_day = nil
      self.clock = self.home_zone = self.home_city = nil
      self.units = Glucose::Units::MMOL
      self.low_mgdl = 70.0
      self.high_mgdl = 180.0
      @visible_steps = nil
    end

    # ---- step machinery ----------------------------------------------------

    def step_index(step) = STEPS.index(step) || 0

    # The ring sweeps over the whole list rather than the path taken, so it
    # moves at the same rate whichever way a person goes.
    def progress(step)
      questions_start = STEPS.index(FIRST_QUESTION)
      index = step_index(step)
      return 0.0 if index < questions_start
      (index - questions_start).to_f / (STEPS.length - 1 - questions_start)
    end

    # The steps this person actually sees. Pens is a dead end - there is nothing
    # after it worth walking to - and the two Nightscout questions only exist
    # for someone whose app uploads to us directly.
    def visible_steps
      @visible_steps ||= STEPS.reject { hidden?(it) }
    end

    def next_step(step)
      path = visible_steps
      index = path.index(step)
      return path.last if index.nil?
      path[[ index + 1, path.length - 1 ].min]
    end

    def previous_step(step)
      path = visible_steps
      index = path.index(step)
      return path.first if index.nil?
      path[[ index - 1, 0 ].max]
    end

    # Continue is refused until the step has what it needs.
    def complete?(step)
      case step
      when "treatment" then treatment.present?
      when "aid" then source_mode.present?
      # Default mode has nothing to type here: the address and the password are
      # ours to hand over, not theirs to find.
      when "connect" then default_mode? || nightscout_credentials?
      when "nsq" then ns_used.present?
      when "import" then import_range == "none" ||
                          (import_range.present? && nightscout_credentials?)
      when "berry" then berry_staged?
      when "name" then name.present?
      # The two dates are asked for, not demanded: a report prints "Not given"
      # where one is missing, and the profile takes it later. A required field
      # only makes people who would rather not say invent one, or leave
      # (user report: "not everyone will add their data there").
      else true
      end
    end

    def nightscout_credentials? = nightscout_url.present? && nightscout_secret.present?

    private

    def hidden?(step)
      # Pens ends the wizard: everything past its own step is unreachable.
      return true if pens? && STEPS.index(step) > STEPS.index("mdi")
      return true if !pens? && step == "mdi"

      # A backup answers most of the questions, and is the history.
      return true if berry_staged? && ANSWERED_BY_A_BACKUP.include?(step)
      return !berry_staged? if step == "berry"

      case step
      when "nsq" then !default_mode?
      when "import" then !default_mode? || ns_used != "yes"
      else false
      end
    end

    public

    def summary
      [
        { label: "Name", value: name.presence || "Not given" },
        { label: "Born", value: date_of_birth ? I18n.l(date_of_birth, format: "%-d %b %Y") : "Not given" },
        { label: "Diagnosed",
          value: diagnosed_on ? I18n.l(diagnosed_on, format: "%-d %b %Y") : "Not given" },
        { label: "Units", value: Glucose::Units.label(units) },
        { label: "Target range",
          value: "#{Glucose::Units.format(low_mgdl, units: units)} to " \
                 "#{Glucose::Units.format(high_mgdl, units: units)} #{Glucose::Units.label(units)}" },
        { label: "Nightscout", value: nightscout_host.presence || "Not connected" }
      ]
    end

    def real_zone(zone) = (zone if zone.present? && ActiveSupport::TimeZone[zone.to_s] && zone.to_s.include?("/"))

    private

    # Year, month and day as the wizard keeps a date: the strings of its three
    # fields, none when there is no date.
    def date_parts(date) = date ? [ date.year.to_s, date.month.to_s, date.day.to_s ] : [ nil, nil, nil ]
  end
end
