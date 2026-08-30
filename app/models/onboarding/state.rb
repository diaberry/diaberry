module Onboarding
  # Everything the wizard has collected so far, held in the session until the
  # last step creates the account in one transaction (SPEC §8.1).
  class State
    SESSION_KEY = "onboarding".freeze

    STEPS = %w[welcome intro name photo dob diagnosed units target nightscout done].freeze

    # The steps that carry a question; the progress ring counts these.
    FIRST_QUESTION = "name".freeze

    ATTRIBUTES = %i[
      name photo_signed_id dob_day dob_month dob_year dx_day dx_month dx_year
      units low_mgdl high_mgdl nightscout_url nightscout_secret nightscout_auth_kind
      nightscout_status nightscout_empty nightscout_timezone timezone webauthn_id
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

    def first_name = name.to_s.strip.split(/\s+/).first.presence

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



    def mgdl? = Glucose::Units.mgdl?(units)

    def nightscout_host
      return nil if nightscout_url.blank?
      nightscout_url.to_s.sub(%r{\Ahttps?://}, "").sub(%r{/+\z}, "")
    end

    def nightscout_connected? = nightscout_status == "ok"

    def ready_to_create? = name.present?

    def photo
      return nil if photo_signed_id.blank?
      ActiveStorage::Blob.find_signed(photo_signed_id)
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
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

    def next_step(step) = STEPS[[ step_index(step) + 1, STEPS.length - 1 ].min]
    def previous_step(step) = STEPS[[ step_index(step) - 1, 0 ].max]

    # Continue is refused until the step has what it needs.
    def complete?(step)
      case step
      when "name" then name.present?
      # Every report carries this, so the wizard asks rather than offering to
      # move past it. When you were diagnosed is not the same: plenty of people
      # do not know the day, and a required field would make them invent one.
      when "dob" then date_of_birth.present?
      when "nightscout" then nightscout_url.present? && nightscout_status == "ok"
      else true
      end
    end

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
  end
end
