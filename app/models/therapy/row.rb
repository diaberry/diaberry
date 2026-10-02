module Therapy
  # One row of the sheet: one setting the user copies off their phone
  # (SPEC §8.11.1).
  #
  # Freestyle text was the first prototype and it was wrong — the user retyped
  # the unit, could write `7U` or `7 u` or `7`, and the diffs became
  # unreadable. **Every setting has a type, and the unit belongs to the
  # setting, so the unit is never typed.**
  #
  # Three classes of row, and the class is not declared: it falls out of
  # whether the loop app ships a default at all.
  #
  # 1. **No default survives** — the schedules, the delivery limits, the
  #    devices. Those values are provably the user's own, so the row is blank
  #    until they write it down, and the first run's gate counts them.
  # 2. **Shown once during the app's own onboarding, pre-filled** — very
  #    likely still the default.
  # 3. **Never shown until the user goes digging** — almost certainly still the
  #    default.
  #
  # 2 and 3 are the same row here: a default is a default. What separates them
  # is only how much a change to one tells you, and that is the timeline's
  # business rather than the sheet's.
  class Row
    TYPES = %w[num bool enum boolnum sched range text hour].freeze

    # A unit written `@g` resolves to the user's glucose unit at format time,
    # and `@g/U` to that unit per unit of insulin. It is the marker that says
    # "this number is a glucose value", which is also what says its default and
    # its bounds are stored in mg/dL (SPEC §4.1).
    GLUCOSE = "@g".freeze

    # The sentinel for "this app ships no default", which is not the same as a
    # default of nil, false or zero — Trio's Max IOB ships at 0 on purpose.
    NO_DEFAULT = :__none__

    attr_reader :id, :name, :type, :unit, :options, :section, :scale

    # `scale: 100` is a ratio the phone stores as 1.2 and shows as 120 %. The
    # tree writes its default, bounds and step the way the phone stores them,
    # the database holds that number, and only the sheet's screen and the
    # editor's field speak in per cent — so `dec` is the shown number's places
    # and the stored one is worked out from it.
    def initialize(id:, name:, type:, section:, unit: "", dec: 0, step: 1,
                   min: nil, max: nil, options: nil, default: NO_DEFAULT,
                   child: false, range: false, scale: 1, hm: false, closed: false, trim: false,
                   shown_when: {})
      raise ArgumentError, "#{type} is not a row type" unless TYPES.include?(type.to_s)

      @id = id.to_s
      @name = name
      @type = type.to_s
      @section = section.to_s
      @unit = unit.to_s
      @dec = dec
      @step = step
      @min = min
      @max = max
      @options = options&.map(&:to_s)&.freeze
      @default = default
      @child = child
      @range = range
      @scale = scale
      @hm = hm
      @closed = closed
      @trim = trim
      @shown_when = alternatives(shown_when)
      freeze
    end

    # `"therapy/basal"`. What the URL carries and what a `therapy_settings` row
    # is keyed on, so it has to be stable — renaming a row id orphans its value.
    def key = "#{section}/#{id}"

    # Class one: the app ships nothing, so the user has to write it down, and
    # the first run will not let them start tracking until they have (§8.11.6).
    def class_one? = @default == NO_DEFAULT

    # In the canonical unit: mg/dL for a glucose row, as written for the rest.
    def default = class_one? ? nil : @default

    def child? = @child

    # A schedule whose value is a low–high pair rather than one number: Loop's
    # Correction Range and AndroidAPS's Target (SPEC §8.11.1). On a `boolnum`
    # the number under the switch is that pair: a Loop preset's Target Range.
    def range? = @range

    def schedule? = type == "sched"

    def glucose? = unit.start_with?(GLUCOSE)

    # A length of time held in minutes and read as Trio reads it: `1 h 30 m`,
    # not `90 min`. The stepper still moves in minutes.
    def hm? = @hm

    # `shown_when: { smb: "Disable on Schedule" }` — the row is on the sheet only
    # while its sibling rows say so, because the phone draws it only then: the
    # From and To of a scheduled pause mean nothing under Don't Disable. The
    # sibling is named by row id and compared with what is saved there (or, for
    # a row nobody has written down, with its default). `{ not: "Disable" }` is
    # "anything but". Every entry has to hold. A hidden row keeps its value.
    #
    # A row id with a slash names a row in another section, `"general/simple"`:
    # AndroidAPS's Simple Mode is a switch on one screen that takes whole
    # screens elsewhere off the phone. An array is alternatives, any one of
    # which is enough: AndroidAPS draws Sensitivity raises target when Autosens
    # is on, or, under Dynamic ISF, when its sensitivity ratio is.
    #
    # Always a list of alternatives, each one a hash of what has to hold; an
    # unconditional row has none.
    attr_reader :shown_when

    def conditional? = shown_when.any?

    # A number the phone prints with only the places it needs: Loop's `1 U/hr`,
    # `0.85 U/hr`, `12.3 g/U`, where Trio prints every place it has. `dec` is
    # then the most places a value may carry, not the number always shown.
    def trim? = @trim

    # An enum whose choices are the app's own list, so there is no `Other…`:
    # "Also Inversely Change" has four answers and nobody's fifth.
    def closed? = @closed

    def scaled? = @scale != 1

    # A stored number as the reader sees it, and what they typed as stored.
    # Rounded to the places the pair of them can carry, so 0.35 does not come
    # back as 0.35000000000000003.
    def shown(stored) = scaled? ? (stored.to_f * @scale).round(STORED_PLACES) : stored

    def stored(typed) = scaled? ? (typed.to_f / @scale).round(stored_places) : typed

    # `"mmol/L"`, `"mg/dL/U"`, `"U/h"`, `""`.
    def unit_label(units) = unit.sub(GLUCOSE, Glucose::Units.label(units))

    # How many decimal places the editor rounds to. A glucose row's answer is
    # the unit's, not the tree's: 5.6 mmol/L is one place and 101 mg/dL is none.
    def dec_for(units)
      return @dec unless glucose?
      Glucose::Units.mgdl?(units) ? 0 : 1
    end

    # What one press of the stepper moves, in the unit on screen.
    def step_for(units)
      return scaled? ? whole(shown(@step)) : @step unless glucose?
      Glucose::Units.mgdl?(units) ? 1 : 0.1
    end

    def min_for(units) = bound(@min, units)
    def max_for(units) = bound(@max, units)

    private

    def alternatives(conditions)
      Array.wrap(conditions).reject(&:blank?).map do |all|
        all.to_h { |id, wanted| [ id.to_s, wanted ] }.freeze
      end.freeze
    end

    # Places a shown number is worked out to before it is printed or compared.
    STORED_PLACES = 6

    def stored_places = Math.log10(@scale).round + @dec

    def bound(value, units)
      return value if value.nil?
      return Glucose::Units.display(value, units: units) if glucose?
      scaled? ? whole(shown(value)) : value
    end

    def whole(number) = number == number.to_i ? number.to_i : number
  end
end
