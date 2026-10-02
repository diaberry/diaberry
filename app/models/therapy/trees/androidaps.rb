module Therapy
  module Trees
    # AndroidAPS's settings, read from `nightscout/AndroidAPS` release 3.4.2.6
    # (`master` was no further on, 2026-10-02): defaults and bounds from
    # `core/keys` (every preference is an enum constant carrying key, default
    # and min/max), the screens and their order from `MyPreferenceFragment` and
    # each plugin's `addPreferenceScreen`, the Profile editor from
    # `ProfileFragment`, its limits from `HardLimits`, and the words from each
    # module's `res/values/strings.xml`. Written up in `docs/2.0/aaps-settings-tree.md`.
    #
    # Eight sections, in the order the phone draws them. Preferences runs
    # General, Overview, Treatments safety, Loop, OpenAPS SMB and Absorption
    # settings; Config Builder and the Profile editor are screens of their own,
    # and sit first because that is where a person starts. Two AndroidAPS facts
    # drive the shape:
    #
    # - **There is no single settings tree.** Everything is a plugin, chosen in
    #   Config Builder, and each brings its own preferences screen. Choosing
    #   the Sensitivity plugin changes what the Absorption settings screen
    #   holds, so the rows under it say which plugin they belong to.
    # - **The therapy schedules are not settings at all** — they live in named
    #   *profiles*, which the user keeps several of and switches between with a
    #   percentage and a time shift. That is why a profile switch is a
    #   treatment at the Beacon door (SPEC §5.6) and why this section carries a
    #   profile name and says so in its note.
    #
    # **Simple Mode ships on, and it takes screens off the phone.** The OpenAPS
    # SMB plugin's whole screen is hidden under it, and so is every key marked
    # `defaultedBySM`: those read as their shipped value whatever is saved. The
    # rows it hides say `shown_when: { "general/simple" => false }`, so a sheet
    # in Simple Mode shows what the phone shows. Max basal and Max IOB are not
    # their shipped 1.0 and 3.0 there at all but worked out from the profile
    # and the last week's boluses (`PreferencesImpl#calculatePreference`), which
    # is a reason for the rows to be off the sheet rather than a value for it.
    #
    # Master ships the SMB family **on** — SMB, SMB-always, with-COB,
    # with-low-TT, after-carbs and UAM — where older documentation says off;
    # the source comments literally say "change from default false". Those are
    # the defaults here.
    #
    # Labels are the phone's own English strings. A unit the phone prints in
    # brackets or at the end of a sentence (`Max allowed bolus [U]`, `... in
    # min`) is the row's `unit` instead, because the sheet says the unit once
    # and never types it. `min_5m_carbimpact` is how the phone spells that
    # row: the string is marked untranslatable and is the key itself.
    #
    # Deliberately left out: the Units row, as from the other two apps (the
    # sheet is in the user's own unit); APS Mode, which is a running mode picked
    # from the Loop menu and logged as a treatment, not a setting; the OpenAPS
    # AMA screen, a legacy algorithm; AutoISF, which only a dev build lists;
    # and the Overview screen's buttons, alerts and status lights.
    #
    # **Not modelled:** how long a Profile switch runs. It is a field of the
    # dialog rather than a standing value, and the sheet holds standing values.
    # SMB-always and SMB-after-carbs are drawn only when the BG source supports
    # advanced filtering; xDrip+ and Nightscout decide that at run time, so
    # they are treated as supporting it.
    Androidaps = Tree.define(:androidaps, title: "AndroidAPS") do
      # What Simple Mode hides, and what the OpenAPS SMB screen hides with it.
      off_simple = { "general/simple" => false }

      # BG sources that cannot do the filtering SMB-always needs
      # (`advancedFilteringSupported()` is false in each).
      no_filtering = [ "Glimp", "Glunovo", "Intelligo", "MM640g", "Poctech",
                       "SI App", "Sino App", "Tomato (MiaoMiao)" ]
      cgm = "devices/cgm"

      section :general, "General" do
        group do
          bool :simple, "Simple mode", default: true
        end
      end

      # Config Builder's own order: Insulin, BG Source, Smoothing, Pump,
      # Sensitivity detection, APS. Plugin names are the ones its list prints,
      # in its order; the Omnipod plugins call themselves just `Omnipod`
      # (Eros) and `Dash`.
      section :devices, "Config Builder" do
        group do
          # The plugin is the insulin: AndroidAPS has no brand to pick, and the
          # curve follows from this. Class one, because Setup Wizard asks.
          enum :insulin, "Insulin",
               options: [ "Rapid-Acting Oref", "Ultra-Rapid Oref", "Lyumjev", "Free-Peak Oref" ]
          num :insulinpeak, "Peak Time", unit: "min", dec: 0, step: 1, min: 35, max: 120,
              default: 75, child: true, shown_when: { insulin: "Free-Peak Oref" }
          enum :cgm, "BG Source",
               options: [ "xDrip+ BG", "NSClient BG", "MM640g", "Glimp", "BYODA", "Poctech",
                          "Tomato (MiaoMiao)", "Glunovo", "Intelligo", "Syai", "SI App",
                          "Sino App" ]
          enum :smoothing, "Smoothing",
               options: [ "No smoothing", "Exponential smoothing", "Average smoothing" ],
               default: "No smoothing", closed: true
          enum :pump, "Pump",
               options: [ "DanaR", "DanaR Korean", "DanaRv2", "Dana-i/RS", "Accu-Chek Insight",
                          "Accu-Chek Combo", "Omnipod", "Dash", "Medtronic", "Diaconn G8",
                          "EOPatch2", "Medtrum", "Equil", "Virtual Pump" ]
          # Oref1 is the one that does UAM, so it is the one that ships on.
          enum :sens, "Sensitivity detection", options: %w[Oref1 AAPS WeightedAverage],
               default: "Oref1", closed: true
          enum :aps, "APS", options: [ "OpenAPS SMB", "OpenAPS AMA" ], default: "OpenAPS SMB"
        end
      end

      # The Profile editor: the name, then DIA, IC, ISF, Basal and Target in
      # the order of its tabs, under their long labels. Its limits come from
      # `HardLimits`, which follow the patient type; each bound here is the
      # widest of the five, so a value the phone holds is a value the sheet can.
      section :profile, "Profile",
              note: "Your schedules live in a named profile, not in settings. " \
                    "Switching profile changes all of these at once." do
        group do
          text :pname, "Profile name"
          # User-set but floor-bounded at 5 h, and ceilinged at 9 h (10 for
          # pregnancy): between Trio's fixed-default 10 h and Loop's no-DIA-at-all.
          num :dia, "DIA", unit: "h", dec: 1, step: 0.1, min: 5, max: 10
          # AndroidAPS ships no default profile at all, so every value here is
          # the user's own by definition: typed, imported from a settings
          # export, or received from Nightscout.
          sched :ic, "Insulin to Carb ratio", unit: "g/U", dec: 1, step: 0.1, min: 0.3, max: 100
          sched :isf, "Insulin Sensitivity Factor", unit: "@g/U", min: 2, max: 1000
          # The pump decides the range; the biggest any of them allows is 40.
          sched :basal, "Basal rate", unit: "U/h", dec: 2, step: 0.01, min: 0, max: 40
          sched :targets, "Blood Glucose Target", unit: "@g", min: 80, max: 200, range: true
        end

        group "Profile switch" do
          num :psPct, "Percentage", unit: "%", dec: 0, step: 1, min: 30, max: 250, default: 100
          num :psShift, "Time shift", unit: "h", dec: 0, step: 1, min: -23, max: 23, default: 0
        end
      end

      # Overview > Default Temp-Targets: three fixed slots, each a duration and
      # then a target, with a range of its own. Not presets: the phone has no
      # way to add a fourth or take one away, and all six are under Simple Mode's
      # defaults.
      section :adjust, "Default Temp-Targets" do
        group do
          num :eatingsoon_dur, "Eating Soon duration", unit: "min", dec: 0, step: 1,
              min: 15, max: 120, default: 45, shown_when: off_simple
          num :eatingsoon_tgt, "Eating Soon target value", unit: "@g", min: 72, max: 160,
              default: 90, shown_when: off_simple
          num :activity_dur, "Activity duration", unit: "min", dec: 0, step: 1,
              min: 15, max: 600, default: 90, shown_when: off_simple
          num :activity_tgt, "Activity target value", unit: "@g", min: 108, max: 180,
              default: 140, shown_when: off_simple
          num :hypo_dur, "Hypo duration", unit: "min", dec: 0, step: 1,
              min: 15, max: 180, default: 60, shown_when: off_simple
          num :hypo_tgt, "Hypo target value", unit: "@g", min: 108, max: 180,
              default: 160, shown_when: off_simple
        end
      end

      # Patient type and the two maximums ship defaults (adult, 3 U, 48 g), and
      # are class one anyway: they scale everything else, and
      # `aaps-settings-tree.md` says ask for them explicitly rather than assume.
      # Visible under Simple Mode, unlike almost everything after this.
      section :safety, "Treatments safety" do
        group do
          enum :ptype, "Patient type",
               options: [ "Child", "Teenage", "Adult", "Insulin resistant adult", "Pregnancy" ],
               closed: true
          num :maxbolus, "Max allowed bolus", unit: "U", dec: 2, step: 0.05, trim: true,
              min: 0.1, max: 60
          num :maxcarbs, "Max allowed carbs", unit: "g", dec: 0, step: 1, min: 1, max: 200
        end
      end

      # One row. The running mode (Closed, Open, Low Glucose Suspend) is not a
      # preference but a choice in the Loop menu.
      section :loop, "Loop" do
        group do
          num :olnotify, "Minimal request change", unit: "%", dec: 0, step: 1, min: 0, max: 50,
              default: 30, shown_when: off_simple
        end
      end

      # The OpenAPS SMB screen in the order it draws, with the conditions it
      # draws them under (`OpenAPSSMBPlugin#preprocessPreferences`). The whole
      # of it is off the phone under Simple Mode.
      section :algo, "OpenAPS SMB" do
        # Dynamic ISF's rows, and Autosens's, replace one another.
        sensitive = [ off_simple.merge(dynisf: false, useas: true),
                      off_simple.merge(dynisf: true, dynsens: true) ]
        smb_on = off_simple.merge(smb: true)

        group do
          num :maxbasal, "Max U/h a Temp Basal can be set to", unit: "U/h", dec: 2, step: 0.05,
              trim: true, min: 0.1, max: 25, default: 1.0, shown_when: off_simple
          num :maxiob, "Maximum total IOB OpenAPS can't go over", unit: "U", dec: 2, step: 0.05,
              trim: true, min: 0, max: 70, default: 3.0, shown_when: off_simple
          bool :dynisf, "Enable dynamic sensitivity", default: false, shown_when: off_simple
          bool :useas, "Use Autosens feature", default: true,
               shown_when: off_simple.merge(dynisf: false)
          num :dynaf, "DynamicISF Adjustment Factor", unit: "%", dec: 0, step: 1, min: 1,
              max: 300, default: 100, shown_when: off_simple.merge(dynisf: true)
          num :lgs, "BG level below which low glucose suspend occurs", unit: "@g", min: 60,
              max: 100, default: 65, shown_when: off_simple.merge(dynisf: true)
          bool :dynsens,
               "Enable TDD based sensitivity ratio for basal and glucose target modification",
               default: false, shown_when: off_simple.merge(dynisf: true)
          bool :srt, "Sensitivity raises target", default: true, shown_when: sensitive
          bool :rlt, "Resistance lowers target", default: true, shown_when: sensitive
          bool :smb, "Enable SMB", default: true, shown_when: off_simple
          bool :smbhightt, "Enable SMB with high temp targets", default: false,
               shown_when: smb_on
          bool :smbalways, "Enable SMB always", default: true,
               shown_when: smb_on.merge(cgm => { not: no_filtering })
          # With always on, a source that can filter has no use for these; one
          # that cannot never had "always", and is shown them regardless.
          bool :smbcob, "Enable SMB with COB", default: true,
               shown_when: [ smb_on.merge(smbalways: false), smb_on.merge(cgm => { in: no_filtering }) ]
          bool :smblowtt, "Enable SMB with temp targets", default: true,
               shown_when: [ smb_on.merge(smbalways: false), smb_on.merge(cgm => { in: no_filtering }) ]
          bool :smbcarbs, "Enable SMB after carbs", default: true,
               shown_when: smb_on.merge(smbalways: false, cgm => { not: no_filtering })
          num :smbint, "How frequently SMBs will be given", unit: "min", dec: 0, step: 1,
              min: 1, max: 10, default: 3, shown_when: smb_on
          num :smbmin, "Max minutes of basal to limit SMB to", unit: "min", dec: 0, step: 1,
              min: 15, max: 120, default: 30, shown_when: smb_on
          num :uammin, "Max minutes of basal to limit SMB to for UAM", unit: "min", dec: 0,
              step: 1, min: 15, max: 120, default: 30, shown_when: smb_on.merge(uam: true)
          bool :uam, "Enable UAM", default: true, shown_when: off_simple
          num :carbsreq, "Minimum Carbs Required For Suggestion", unit: "g", dec: 0, step: 1,
              min: 1, max: 100, default: 1, shown_when: off_simple
        end

        # The "Advanced Settings" sub-screen at the foot of the same category.
        group "Advanced Settings", fold: true, note: "A screen of its own on the phone." do
          bool :shortavg, "Always use short average delta instead of simple delta",
               default: false, shown_when: off_simple
          num :mdsm, "Max daily safety multiplier", dec: 1, step: 0.1, trim: true, min: 1,
              max: 10, default: 3, shown_when: off_simple
          num :cbsm, "Current basal safety multiplier", dec: 1, step: 0.1, trim: true, min: 1,
              max: 10, default: 4, shown_when: off_simple
        end
      end

      # The Sensitivity plugin's screen, so what it holds depends on which
      # plugin Config Builder has: Oref1 (the default) has the carb impact and
      # one absorption time; AAPS and WeightedAverage share a screen with the
      # other absorption time and the autosens interval. All three end in an
      # Advanced Settings sub-screen of autosens limits. Meal max absorption
      # time is not hidden by Simple Mode; the rest are.
      section :absorb, "Absorption settings" do
        oref1 = { "devices/sens" => "Oref1" }
        others = { "devices/sens" => { not: "Oref1" } }

        group do
          # Always mg/dL per five minutes, whatever the unit on screen: the
          # phone does not convert it, so neither does the sheet.
          num :ci5, "min_5m_carbimpact", unit: "mg/dL/5 min", dec: 1, step: 0.1, trim: true,
              min: 1, max: 12, default: 8, shown_when: off_simple.merge(oref1)
          num :abscut, "Meal max absorption time", unit: "h", dec: 1, step: 0.1, trim: true,
              min: 4, max: 10, default: 6, shown_when: oref1
          num :maxabs, "Meal max absorption time", unit: "h", dec: 1, step: 0.1, trim: true,
              min: 4, max: 10, default: 6, shown_when: others
          # Shipped as 24, and 4 for a child or a teenager.
          num :asper, "Interval for autosens", unit: "h", dec: 0, step: 1, min: 4, max: 24,
              default: 24, shown_when: others
        end

        group "Advanced Settings", fold: true, note: "A screen of its own on the phone." do
          num :asmax, "Max autosens ratio", dec: 2, step: 0.05, trim: true, min: 0.5, max: 3,
              default: 1.2, shown_when: off_simple
          num :asmin, "Min autosens ratio", dec: 2, step: 0.05, trim: true, min: 0.1, max: 1,
              default: 0.7, shown_when: off_simple
        end
      end
    end
  end
end
