require "test_helper"

# The sheet the user keeps by hand of the settings their loop runs on
# (SPEC §8.11, §8.11.2).
class TherapyTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  # A whole day at one value, with the vector an experiment reads.
  def seed_day(date, value)
    midnight = date.in_time_zone("UTC").beginning_of_day
    readings = (0...288).map { [ midnight + (it * 5).minutes, value ] }
    DayStat.create!(day: date, readings_count: 288, expected_count: 288,
                    avg_mgdl: value.to_f, sd_mgdl: 10.0, min_mgdl: value, max_mgdl: value,
                    pct_vlow: 0.0, pct_low: 0.0, pct_target: value < 180 ? 100.0 : 0.0,
                    pct_high: value < 180 ? 0.0 : 100.0, pct_vhigh: 0.0, sensor_pct: 100.0,
                    range_low_mgdl: 70.0, range_high_mgdl: 180.0,
                    hourly: DayStat.hourly_from(readings, low: 70.0, high: 180.0,
                                                zones: "UTC"))
  end

  def sign_in_running(app)
    @user = create_user_with_passkey(aid_app: app)
    Current.user = @user
    sign_in_with_passkey
    @user
  end

  # ---- the tab exists only once an AID app is known (D3) ---------------

  test "a Sidecar user has no Therapy tab and no page behind it" do
    sign_in_running(nil)

    get diary_path
    assert_response :success
    assert_select ".tabs a", 4
    assert_select ".tabs a", text: "Therapy", count: 0

    get therapy_path
    assert_redirected_to diary_path(length: 14)
    assert_equal 0, Therapy::Sheet.count, "and nothing was made on the way"
  end

  # Every screen that draws the strip, with an app and without: the tab is one
  # partial and a missing link would be missing everywhere.
  STRIPPED_SCREENS = %i[diary patterns appointment_desk reports therapy].freeze

  test "the tab appears on every screen that has a strip, and on none without an app" do
    sign_in_running("trio")
    screens = STRIPPED_SCREENS.map { send("#{it}_path") } + [ day_path(Current.today) ]

    screens.each do |path|
      get path
      assert_response :success
      assert_select ".tabs a", 5, "#{path} should draw the whole strip"
      assert_select ".tabs a", text: "Therapy", count: 1, message: path
    end

    @user.update!(aid_app: nil, source_mode: "sidecar")

    (screens - [ therapy_path ]).each do |path|
      get path
      assert_response :success
      assert_select ".tabs a", 4, "#{path} should drop the Therapy tab"
      assert_select ".tabs a", text: "Therapy", count: 0, message: path
    end
  end

  # Profile is the one data screen with no strip at all — its header is
  # "‹ Back to your data" instead (SPEC §7.2) — so it can neither gain nor
  # lose a Therapy tab, and the change must not have given it one.
  test "profile has no tab strip either way" do
    sign_in_running("trio")

    get profile_path
    assert_response :success
    assert_select ".tabs", 0

    @user.update!(aid_app: nil, source_mode: "sidecar")
    get profile_path
    assert_response :success
    assert_select ".tabs", 0
  end

  # ---- the page ---------------------------------------------------------

  test "the title names the app and there is no subtitle" do
    sign_in_running("androidaps")

    get therapy_path

    assert_response :success
    assert_select ".page-title", text: "How my AndroidAPS is set up right now"
    # The page never claims to know anything about the pump.
    assert_select ".card__body", text: /synced|currently active/, count: 0
  end

  test "each app's sheet shows its own sections, all of them collapsed" do
    sign_in_running("trio")

    # AndroidAPS has eight, and Simple Mode, which ships on, takes three of them
    # off the phone: Default Temp-Targets, Loop and OpenAPS SMB.
    { "trio" => 5, "loop" => 4, "androidaps" => 5 }.each do |app, count|
      @user.update!(aid_app: app)

      get therapy_path

      assert_select ".th-sheet .th-section", count, "#{app} should have #{count} sections"
      assert_select ".th-section.is-open", 0, "#{app} should open nothing on load"
      assert_select ".th-row", 0, "#{app} should draw no rows until a section is open"
    end
  end

  test "the sections are the ones the app's own settings screen has" do
    sign_in_running("loop")

    get therapy_path

    # Loop's Settings screen opens on Closed Loop and Dosing Strategy, then
    # Configuration, then the pump and CGM.
    assert_equal [ "Dosing and algorithm", "Therapy Settings", "Devices", "Presets" ],
                 css_select(".th-section__name").map(&:text)
  end

  test "one section opens from the query string, and only one" do
    sign_in_running("trio")

    get therapy_path(section: "therapy")

    assert_select ".th-section.is-open", 1
    assert_select ".th-section.is-open .th-section__name", text: "Therapy"
    # Nine rows: the four schedules and the five limits.
    assert_select ".th-section.is-open .th-row", 9
    assert_select ".th-row__name", text: "Basal Rates"
    assert_select ".th-row__name", text: "Minimum Safety Threshold"
    # And nothing from any other section.
    assert_select ".th-row__name", text: "Autosens Max", count: 0
  end

  # The window rides along, so the rail beside the sheet and the period control
  # above it survive opening a section.
  test "an open section's header links to closing it, keeping the window" do
    sign_in_running("trio")

    get therapy_path(section: "algo")

    open_head = css_select(".th-section.is-open .th-section__head").sole
    assert_equal therapy_path(length: 14), open_head["href"]
    closed = css_select(".th-section:not(.is-open) .th-section__head").first
    assert_equal therapy_path(length: 14, section: "devices"), closed["href"]
  end

  test "a section with no rows written down says how many want writing" do
    sign_in_running("trio")

    get therapy_path

    counts = css_select(".th-section__count").map { it.text.strip }
    assert_equal [ "3 to write down", "9 to write down", "31 to check",
                   "10 to check", "None yet" ], counts
    assert_select ".th-section__count--wanted", 2
    assert_select ".th-section__count--quiet", 3
  end

  test "the header stops asking once the section has nothing blank left" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    %w[pump cgm insulintype].each do |id|
      sheet.setting("devices/#{id}").update!(state: "own", data: "Something")
    end

    get therapy_path

    assert_equal "1 to check", css_select(".th-section__count").first.text.strip
  end

  test "a section with nothing left to say says nothing" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.settings.where(key: sheet.tree.section("devices").rows.map(&:key))
         .update_all(state: "own")

    get therapy_path

    heads = css_select(".th-section")
    assert_equal 0, heads.first.css(".th-section__count").length,
                 "Devices has nothing blank and nothing on a default"
  end

  # ---- groups, folds and children --------------------------------------

  test "a captioned group labels its rows" do
    sign_in_running("trio")

    get therapy_path(section: "therapy")

    assert_select ".th-group__caption", text: "Units and Limits"
  end

  test "a foldable group is closed until the query string opens it" do
    sign_in_running("trio")

    get therapy_path(section: "algo")

    assert_select ".th-group__fold", 1
    assert_select ".th-group__fold.is-open", 0
    assert_select ".th-group__note", text: "Most users do not need to adjust these."
    assert_select ".th-row__name", text: "Max Daily Safety Multiplier", count: 0

    get therapy_path(section: "algo", fold: "algo/additionals")

    assert_select ".th-group__fold.is-open", 1
    assert_select ".th-row__name", text: "Max Daily Safety Multiplier"
    # Closing it again is the same link with no fold.
    assert_equal therapy_path(length: 14, section: "algo"),
                 css_select(".th-group__fold.is-open").sole["href"]
  end

  test "the settings that only apply under a toggle are indented, and only there while it is on" do
    sign_in_running("trio")
    Therapy::Sheet.current.setting("algo/disf").update!(data: true)

    get therapy_path(section: "algo")

    child = css_select(".th-row--child .th-row__name").map(&:text)
    assert_includes child, "Sigmoid or Logarithmic"
    assert_includes child, "Adjustment Factor"
    assert_not_includes child, "Dynamic ISF", "the toggle is not a child"
  end

  # Trio draws a row only while the choice above it says so: the four ways of
  # enabling SMBs short of always are gone once Always is on, and Dynamic ISF's
  # factors are gone until it is switched on — and then only the curve's own.
  # AndroidAPS ships with Simple Mode on, and under it the phone has no OpenAPS
  # SMB screen at all (`preferencesVisibleInSimpleMode(false)`); the sheet
  # follows its own switch, which is a row like any other.
  test "an AndroidAPS sheet in Simple Mode has the screens its phone has" do
    sign_in_running("androidaps")

    get therapy_path
    assert_equal [ "General", "Config Builder", "Profile", "Treatments safety",
                   "Absorption settings" ],
                 css_select(".th-section__name").map { it.text.strip }

    get therapy_path(section: "algo")
    assert_select ".th-row", 0, "a section that is not there opens nothing"
  end

  test "turning Simple Mode off brings the rest of AndroidAPS's screens onto the sheet" do
    sign_in_running("androidaps")

    patch therapy_setting_path(key: "general/simple"), params: { value: "0", section: "general" }

    get therapy_path
    assert_equal [ "General", "Config Builder", "Profile", "Default Temp-Targets",
                   "Treatments safety", "Loop", "OpenAPS SMB", "Absorption settings" ],
                 css_select(".th-section__name").map { it.text.strip }

    get therapy_path(section: "algo")
    assert_select ".th-row__name", text: "Maximum total IOB OpenAPS can't go over"
    assert_select ".th-row__name", text: "Enable SMB"
  end

  test "a row that the phone draws only under a choice is on the sheet only under it" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    names = lambda do
      get therapy_path(section: "algo")
      css_select(".th-row__name").map(&:text)
    end

    shown = names.call
    assert_includes shown, "Enable SMB With COB"
    assert_not_includes shown, "Adjustment Factor"
    assert_not_includes shown, "Weighted Average of TDD"

    sheet.setting("algo/smbalways").update!(data: true)
    sheet.setting("algo/disf").update!(data: true)
    shown = names.call
    assert_not_includes shown, "Enable SMB With COB"
    assert_not_includes shown, "Enable SMB With High Glucose"
    assert_includes shown, "Adjustment Factor"
    assert_not_includes shown, "Sigmoid Adjustment Factor", "the other curve's factor"
    assert_includes shown, "Weighted Average of TDD"

    sheet.setting("algo/dcurve").update!(data: "Sigmoid")
    shown = names.call
    assert_includes shown, "Sigmoid Adjustment Factor"
    assert_not_includes shown, "Adjustment Factor"
  end

  test "a hidden row keeps what it holds, and counts for nothing while it is hidden" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.setting("algo/afsig").update!(state: "own", data: 0.6)

    get therapy_path(section: "algo")
    before = css_select(".th-section__count").map { it.text.strip }

    assert_not_includes css_select(".th-row__name").map(&:text), "Sigmoid Adjustment Factor"
    assert_equal 0.6, sheet.reload.setting("algo/afsig").data
    assert_includes before, "31 to check"
  end

  test "an adjustment shows its pause hours, SMB minutes and duration only under their choice" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole
    set = ->(id, value) { Therapy::Sheet.current.setting(preset.setting_key(id)).update!(data: value) }
    names = lambda do
      get therapy_path(section: "adjust", fold: "preset-#{preset.id}")
      css_select(".th-row__name").map(&:text)
    end

    shown = names.call
    assert_equal [ "Basal Rate Adjustment", "Also Inversely Change", "Override Target",
                   "Disable SMBs", "Override Max SMB Minutes", "Enable Indefinitely" ], shown

    set.call("smb", "Disable on Schedule")
    assert_includes names.call, "Disable SMBs From"
    assert_includes names.call, "Disable SMBs To"

    set.call("smbadv", true)
    assert_includes names.call, "SMB Minutes"
    assert_includes names.call, "UAM Minutes"

    # Disabled outright, there are no SMBs to give minutes to.
    set.call("smb", "Disable")
    shown = names.call
    assert_not_includes shown, "Override Max SMB Minutes"
    assert_not_includes shown, "SMB Minutes"
    assert_not_includes shown, "Disable SMBs From"

    set.call("indef", false)
    assert_includes names.call, "Duration"
  end

  test "a section's note explains a shape the user did not choose" do
    sign_in_running("androidaps")

    get therapy_path(section: "profile")

    assert_select ".th-section__note",
                  text: /Your schedules live in a named profile, not in settings/
  end

  # ---- what a row reads -------------------------------------------------

  test "a row shows its standing value in the reader's own unit" do
    sign_in_running("trio")

    get therapy_path(section: "algo", fold: "algo/additionals")

    values = row_values
    assert_equal "120%", values["Autosens Max"]
    assert_equal "Off", values["Enable UAM"]
    assert_equal "30 min", values["Max SMB Basal Minutes"]
    assert_equal "20%", values["Max Allowed Glucose Rise for SMB"]
    assert_equal "8.9 mmol/L", values["Half Basal Exercise Target"]
    assert_equal "Off", values["Enable SMB With High Glucose"]
  end

  test "the same sheet in mg/dL reads in mg/dL" do
    sign_in_running("trio")
    @user.update!(units: "mgdl")

    get therapy_path(section: "algo")

    assert_equal "160 mg/dL", row_values["Half Basal Exercise Target"]
  end

  test "a row nobody has written down reads as a dash" do
    sign_in_running("trio")

    get therapy_path(section: "therapy")

    assert_equal "—", row_values["Basal Rates"]
    assert_select ".th-row__value--blank", 9
  end

  test "a schedule collapses to a span and a count" do
    sign_in_running("trio")
    Therapy::Sheet.current.setting("therapy/basal").update!(
      state: "own",
      data: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 },
              { "t" => "12:30", "v" => 0.8 }, { "t" => "17:00", "v" => 0.9 },
              { "t" => "21:00", "v" => 0.85 }, { "t" => "23:00", "v" => 0.75 } ]
    )

    get therapy_path(section: "therapy")

    assert_equal "6 segments", row_values["Basal Rates"]
    assert_select ".th-row__value--own", 1
  end

  # ---- presets ----------------------------------------------------------

  test "a preset section shows one group per preset the user built" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    Therapy::Seed.fill_preset(sheet.presets.create!(kind: "adjustment", name: "Sleep",
                                                    position: 0))
    Therapy::Seed.fill_preset(sheet.presets.create!(kind: "temp_target", name: "Walk",
                                                    position: 1))

    get therapy_path(section: "adjust")

    assert_equal [ "Override · Sleep", "Temp Target · Walk" ],
                 css_select(".th-group__caption").map(&:text)
    assert_select ".th-section__count", text: /None yet/, count: 0

    # Shut until asked for, each saying in a few words what is inside it — so a
    # list of presets reads without opening one.
    assert_select ".th-section.is-open .th-row", 0
    assert_equal [ "100% · Indefinite", "8.0 mmol/L · 1 h" ],
                 css_select(".th-group__note").map(&:text)
    # And the ✕ that removes one sits beside its fold, not inside it.
    assert_select ".th-group__foldrow > a.th-group__fold", 2
    assert_select ".th-group__foldrow > a.th-group__drop", 2

    # One open at a time, the way the sheet's sections are.
    get therapy_path(section: "adjust", fold: "preset-#{sheet.presets.first.id}")
    # Six of its eleven rows: the rest wait on a choice.
    assert_select ".th-section.is-open .th-row", 6
    assert_equal "100%", row_values["Basal Rate Adjustment"]
  end

  # A fold used to shut the moment a row inside it was tapped, because the tap
  # did not say which fold it came from — and the editor went with it.
  test "a row inside a fold keeps its fold open through a tap, a cancel and a save" do
    sign_in_running("trio")

    get therapy_path(section: "algo", fold: "algo/additionals")
    tap = css_select(".th-row__tap").map { it["href"] }.find { it.include?("mdsm") }
    assert_includes tap, "fold=algo%2Fadditionals"

    get tap
    assert_select ".th-open__name", text: "Max Daily Safety Multiplier"
    assert_select "input[type=hidden][name=fold][value=?]", "algo/additionals"
    assert_select "a.th-open__cancel[href*='fold=algo%2Fadditionals']", 1

    # And a link that names only the row still opens the group it is in.
    get therapy_path(section: "algo", open: "algo/mdsm")
    assert_select ".th-open__name", text: "Max Daily Safety Multiplier"

    patch therapy_setting_path(key: "algo/mdsm"),
          params: { value: "350", section: "algo", fold: "algo/additionals" }
    assert_redirected_to therapy_path(length: 14, section: "algo", fold: "algo/additionals")
    assert_equal 3.5, Therapy::Sheet.current.setting("algo/mdsm").data
  end

  # ---- the shell --------------------------------------------------------

  test "the rail is the one every other screen draws" do
    sign_in_running("trio")

    get therapy_path

    assert_select ".rail .rail-tile--tir", 1
    assert_select ".rail .rail-tile__label", text: "Average glucose"
    assert_select ".th-sheet", 1
  end

  test "every caret on the page is the same glyph" do
    sign_in_running("trio")

    get therapy_path(section: "algo")

    carets = css_select(".th-caret svg path")
    assert_operator carets.length, :>, 1
    assert_equal [ "M1 1l4.5 4.5L10 1" ], carets.map { it["d"] }.uniq
  end

  # ---- the change sheet (SPEC §8.11.3) ---------------------------------

  test "a row opens its change sheet in place of itself" do
    sign_in_running("trio")

    get therapy_path(section: "algo", open: "algo/asmax")

    assert_select ".th-row.is-open", 1
    assert_select ".th-sheet-open", 1
    assert_select ".th-open__name", text: "Autosens Max"
    assert_select ".th-open__was", text: "120%"
    assert_select ".th-open__hint", text: "Trio's default, not yours yet"
    # The row it replaced has no tap target any more, and no other row opened.
    assert_select ".th-row.is-open .th-row__tap", 0
    assert_select ".th-sheet-open", 1
  end

  test "each type of row opens the editor it needs" do
    sign_in_running("trio")

    get therapy_path(section: "algo", open: "algo/asmax")
    assert_select ".th-step__input[type=number][step='5'][min='50'][max='200']", 1

    get therapy_path(section: "devices", open: "devices/smooth")
    assert_select ".th-toggle", 1
    assert_select "input[type=checkbox][name=value]", 1

    get therapy_path(section: "devices", open: "devices/pump")
    assert_select ".th-open__chips .chip", 9
    assert_select ".th-open__other[placeholder=?]", "Type it as Trio calls it"

    add_preset(kind: "adjustment", name: "Sleep")
    target = Therapy::Sheet.current.presets.sole.setting_key("target")
    get therapy_path(section: "adjust", open: target)
    assert_select ".th-open__boolnum input[type=checkbox][name=on]", 1
    assert_select ".th-open__revealed .th-step__input", 1

    get therapy_path(section: "therapy", open: "therapy/basal")
    assert_select ".th-sched", 1
    assert_select ".th-sched__add", 1

    @user.update!(aid_app: "loop")
    get therapy_path(section: "therapy", open: "therapy/premeal")
    assert_select ".th-open__pair .th-step", 2

    @user.update!(aid_app: "androidaps")
    get therapy_path(section: "profile", open: "profile/pname")
    assert_select "input[type=text][name=value]", 1
  end

  # A glucose row's bounds and step are the unit's, not the tree's.
  test "an editor's bounds follow the unit on screen" do
    sign_in_running("trio")

    get therapy_path(section: "algo", open: "algo/hbet")
    assert_select ".th-step__input[step='0.1'][min='5.8'][max='16.6']", 1
    assert_select ".th-step__unit", text: "mmol/L"

    @user.update!(units: "mgdl")
    get therapy_path(section: "algo", open: "algo/hbet")
    assert_select ".th-step__input[step='1'][min='105'][max='300']", 1
    assert_select ".th-step__unit", text: "mg/dL"
  end

  test "a range-valued schedule gives every segment two numbers" do
    sign_in_running("loop")
    Therapy::Sheet.current.setting("therapy/correction").update!(
      state: "own", data: [ { "t" => "00:00", "v" => [ 100, 120 ] } ]
    )

    get therapy_path(section: "therapy", open: "therapy/correction")

    assert_select ".th-sched__step input[name='steps[][v]']", 1
    assert_select ".th-sched__step input[name='steps[][high]']", 1
  end

  # Exactly one of the change sheet and a timeline editor at a time.
  test "opening a timeline editor closes the change sheet" do
    sign_in_running("trio")

    get therapy_path(section: "algo", open: "algo/asmax", edit: "7")

    assert_select ".th-sheet-open", 0
    assert_select ".th-row__tap", minimum: 1
  end

  # ---- saving ----------------------------------------------------------

  test "a save patches the setting and comes back to the section it came from" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "algo/smbmin"), params: { value: "90", section: "algo" }

    assert_redirected_to therapy_path(length: 14, section: "algo")
    setting = Therapy::Sheet.current.setting("algo/smbmin")
    assert_equal 90, setting.data
    assert_equal "own", setting.state
    assert_equal Current.today, setting.changed_on
  end

  test "a save logs an entry once tracking has started, and none before" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "algo/asmax"), params: { value: "140" }
    assert_equal 0, Therapy::Sheet.current.entries.count
    assert_equal 1.4, Therapy::Sheet.current.setting("algo/asmax").data

    Therapy::Sheet.current.update!(started_on: Current.today)
    patch therapy_setting_path(key: "algo/asmax"),
          params: { value: "150", reason: "Letting it lean harder." }

    entry = Therapy::Sheet.current.entries.sole
    assert_equal "change", entry.kind
    assert_equal "Autosens Max", entry.setting_name
    assert_equal 1.4, entry.old_data
    assert_equal 1.5, entry.new_data
    assert_equal "Letting it lean harder.", entry.reason
    assert_equal Current.today, entry.changed_on
  end

  test "the first value a blank row gets is its own kind of entry" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch therapy_setting_path(key: "therapy/iob"), params: { value: "3" }

    entry = Therapy::Sheet.current.entries.sole
    assert_equal "written_down", entry.kind
    assert_nil entry.old_data
    assert_equal 3, entry.new_data
    assert_equal "written down as 3 U",
                 Therapy::Diff.delta(Therapy::Tree.for("trio").row("therapy/iob"),
                                     entry.old_data, entry.new_data, units: "mmol",
                                     first_write: true)
  end

  test "a value that reads the same is not saved and not logged" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch therapy_setting_path(key: "algo/asmax"), params: { value: "120" }

    assert_redirected_to therapy_path(length: 14)
    assert_equal 0, Therapy::Sheet.current.entries.count
    assert_equal "default", Therapy::Sheet.current.setting("algo/asmax").state
  end

  test "a number outside the row's bounds is refused rather than clamped" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "algo/asmax"), params: { value: "900" }

    assert_equal 1.2, Therapy::Sheet.current.setting("algo/asmax").data
    assert_equal "default", Therapy::Sheet.current.setting("algo/asmax").state
  end

  # Trio's ratios read in per cent and move in the steps its pickers do; the
  # database keeps the fraction the phone keeps.
  test "a ratio is typed in per cent and stored as the phone's fraction" do
    sign_in_running("trio")

    Therapy::Sheet.current.setting("algo/disf").update!(data: true)
    patch therapy_setting_path(key: "algo/af"), params: { value: "85" }
    assert_equal 0.85, Therapy::Sheet.current.setting("algo/af").data

    patch therapy_setting_path(key: "algo/asmax"), params: { value: "125" }
    assert_equal 1.25, Therapy::Sheet.current.setting("algo/asmax").data

    get therapy_path(section: "algo")
    assert_equal "85%", row_values["Adjustment Factor"]
    assert_equal "125%", row_values["Autosens Max"]

    Therapy::Sheet.current.setting("algo/dcurve").update!(data: "Sigmoid")
    get therapy_path(section: "algo")
    assert_equal "50%", row_values["Sigmoid Adjustment Factor"]
  end

  test "Weighted Average of TDD is a plain per cent, with no switch" do
    sign_in_running("trio")
    Therapy::Sheet.current.setting("algo/disf").update!(data: true)

    get therapy_path(section: "algo", open: "algo/wtdd")
    assert_select ".th-open__boolnum", 0
    assert_select ".th-step__input[step='5'][min='5'][max='100']", 1
    assert_select ".th-step__unit", text: "%"

    patch therapy_setting_path(key: "algo/wtdd"), params: { value: "50" }
    assert_equal 0.5, Therapy::Sheet.current.setting("algo/wtdd").data

    get therapy_path(section: "algo")
    assert_equal "50%", row_values["Weighted Average of TDD"]
  end

  test "the safety threshold takes half-mmol values across Trio's whole range" do
    sign_in_running("trio")

    get therapy_path(section: "therapy", open: "therapy/thresh")
    assert_select ".th-step__input[step='0.1'][min='3.3'][max='6.7']", 1

    { "3.5" => 63, "5.5" => 99, "6.5" => 117 }.each do |typed, stored|
      patch therapy_setting_path(key: "therapy/thresh"), params: { value: typed }
      assert_equal stored, Therapy::Sheet.current.setting("therapy/thresh").data, typed
    end

    patch therapy_setting_path(key: "therapy/thresh"), params: { value: "6.9" }
    assert_equal 117, Therapy::Sheet.current.setting("therapy/thresh").data
  end

  test "a glucose value comes back as whole mg/dL, whichever unit it was typed in" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "algo/hbet"), params: { value: "7.8" }
    assert_equal 141, Therapy::Sheet.current.setting("algo/hbet").data

    @user.update!(units: "mgdl")
    patch therapy_setting_path(key: "algo/smbhigh"), params: { value: "120", on: "1" }
    assert_equal({ "on" => true, "val" => 120 }, Therapy::Sheet.current.setting("algo/smbhigh").data)
  end

  test "an option typed under Other… is what gets written down" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "devices/pump"),
          params: { value: "__other__", other: "Omnipod 5" }

    assert_equal "Omnipod 5", Therapy::Sheet.current.setting("devices/pump").data
  end

  test "an option nobody offered is refused" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "devices/insulintype"), params: { value: "Actrapid" }

    assert Therapy::Sheet.current.setting("devices/insulintype").blank?
  end

  test "a schedule arrives as segments and is stored in time order" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "therapy/basal"), params: {
      steps: [ { t: "06:00", v: "0.85" }, { t: "00:00", v: "0.70" } ]
    }

    assert_equal [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 } ],
                 Therapy::Sheet.current.setting("therapy/basal").data
  end

  test "two segments starting at the same minute are refused" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "therapy/basal"), params: {
      steps: [ { t: "00:00", v: "0.70" }, { t: "00:00", v: "0.85" } ]
    }

    assert Therapy::Sheet.current.setting("therapy/basal").blank?
  end

  test "a toggle turned off keeps the number it was holding" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    key = Therapy::Sheet.current.presets.sole.setting_key("target")

    patch therapy_setting_path(key: key), params: { value: "7.0", on: "1" }
    assert_equal({ "on" => true, "val" => 126 }, Therapy::Sheet.current.setting(key).data)

    patch therapy_setting_path(key: key), params: { value: "7.0" }
    assert_equal({ "on" => false, "val" => 126 }, Therapy::Sheet.current.setting(key).data)
  end

  # The numbers a Loop phone holds, which the sheet used to round: a pod gives
  # 0.05 U, a Minimed 523 gives 0.025 U/hr under 1, a carb ratio has a tenth.
  test "a Loop user can write down the numbers Loop's own pickers give" do
    sign_in_running("loop")

    patch therapy_setting_path(key: "therapy/maxbolus"), params: { value: "7.5", section: "therapy" }
    patch therapy_setting_path(key: "therapy/maxbasal"), params: { value: "3.35", section: "therapy" }
    patch therapy_setting_path(key: "therapy/cr"),
          params: { steps: [ { t: "00:00", v: "12.3" } ], section: "therapy" }
    patch therapy_setting_path(key: "therapy/basal"),
          params: { steps: [ { t: "00:00", v: "0.825" }, { t: "06:00", v: "6.5" } ],
                    section: "therapy" }

    sheet = Therapy::Sheet.current
    assert_equal [ 7.5, 3.35, [ { "t" => "00:00", "v" => 12.3 } ] ],
                 [ sheet.setting("therapy/maxbolus").data, sheet.setting("therapy/maxbasal").data,
                   sheet.setting("therapy/cr").data ]

    get therapy_path(section: "therapy")
    assert_equal "7.5 U", row_values["Maximum Bolus"]
    assert_equal "3.35 U/hr", row_values["Maximum Basal Rate"]
    assert_equal "12.3 g/U", row_values["Carb Ratios"]
    assert_equal "2 segments", row_values["Basal Rates"]
    get therapy_path(section: "therapy", open: "therapy/basal")
    assert_select ".th-sched__value[step='0.025'][min='0'][max='30'][value='0.825']"

    get therapy_path(section: "therapy", open: "therapy/maxbolus")
    assert_select ".th-step__input[value=?][step='0.05'][min='0.05'][max='30']", "7.5"
    assert_select ".th-step__unit", text: "U"
  end

  test "Loop's Therapy Settings open in the phone's order, without the rows a stock phone lacks" do
    sign_in_running("loop")

    get therapy_path(section: "therapy")

    assert_equal [ "Glucose Safety Limit", "Correction Range", "Pre-Meal Range", "Carb Ratios",
                   "Basal Rates", "Maximum Basal Rate", "Maximum Bolus", "Insulin Sensitivities" ],
                 css_select(".th-row .th-row__name").map { it.text.strip }
    # Onboarding lets Pre-Meal Range go unset, so it starts Off and is not blank.
    assert_equal "Off", row_values["Pre-Meal Range"]
    assert_equal "—", row_values["Carb Ratios"]
  end

  test "a duration of a whole hour opens with its minutes box empty, and a short one with its hours empty" do
    sign_in_running("trio")
    add_preset(kind: "temp_target", name: "Walk")
    preset = Therapy::Sheet.current.presets.sole
    duration = preset.setting_key("dur")

    patch therapy_setting_path(key: duration), params: { value: "60", section: "adjust" }
    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", open: duration)
    assert_select ".th-duration input[data-duration-target=hours][value='1']", 1
    assert_select ".th-duration input[data-duration-target=minutes][value='']", 1

    patch therapy_setting_path(key: duration), params: { value: "30", section: "adjust" }
    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", open: duration)
    assert_select ".th-duration input[data-duration-target=hours][value='']", 1
    assert_select ".th-duration input[data-duration-target=minutes][value='30']", 1
  end

  # Loop's countdown moves by quarter hours, and so does the minutes box.
  test "Loop's preset duration takes the same two boxes, moving by quarter hours" do
    sign_in_running("loop")
    add_preset(kind: "preset", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", open: preset.setting_key("dur"))
    assert_select ".th-duration[data-duration-step-value='15'][data-duration-min-value='15']", 1
    assert_select ".th-duration input[name=value][value='60'][step='15'][min='15'][max='1425']", 1
    assert_select ".th-duration input[data-duration-target=hours][value='1']", 1
  end

  test "a Loop preset's target range is a low and a high, and its duration is a switch and a length" do
    sign_in_running("loop")
    add_preset(kind: "preset", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole
    target = preset.setting_key("tgt")
    data = ->(id) { Therapy::Sheet.current.setting(preset.setting_key(id)).data }
    fold = "preset-#{preset.id}"

    get therapy_path(section: "adjust", fold: fold, open: target)
    assert_select ".th-open__pair .th-step__input[name=value]", 1
    assert_select ".th-open__pair .th-step__input[name=high]", 1

    patch therapy_setting_path(key: target), params: { value: "7.8", high: "8.9", on: "1", section: "adjust" }
    assert_equal({ "on" => true, "val" => [ 141, 160 ] }, data.("tgt"))

    # The low cannot be above the high.
    patch therapy_setting_path(key: target), params: { value: "9.5", high: "8.9", on: "1", section: "adjust" }
    assert_equal({ "on" => true, "val" => [ 141, 160 ] }, data.("tgt"))

    get therapy_path(section: "adjust", fold: fold)
    assert_equal "On · 7.8–8.9 mmol/L", row_values["Target Range"]
    assert_equal "100%", row_values["Overall Insulin Needs"]

    # A new preset runs for an hour, as Loop's does; the length hides when the
    # preset runs indefinitely, and keeps what it held.
    assert_equal [ 60, false ], [ data.("dur"), data.("indef") ]
    assert_equal "1 h", row_values["Duration"]
    patch therapy_setting_path(key: preset.setting_key("dur")), params: { value: "45", section: "adjust" }
    assert_equal 45, data.("dur")
    patch therapy_setting_path(key: preset.setting_key("indef")), params: { value: "1", section: "adjust" }
    get therapy_path(section: "adjust", fold: fold)
    assert_not_includes row_values.keys, "Duration"
    assert_equal "On", row_values["Enable Indefinitely"]
    assert_equal 45, data.("dur")
  end

  test "a setting nobody has heard of is not found" do
    sign_in_running("trio")

    patch therapy_setting_path(key: "algo/nothing"), params: { value: "1" }

    assert_response :not_found
  end

  test "a Sidecar user cannot write a setting down" do
    sign_in_running("trio")
    Therapy::Sheet.current
    @user.update!(aid_app: nil, source_mode: "sidecar")

    patch therapy_setting_path(key: "algo/asmax"), params: { value: "140" }

    assert_redirected_to diary_path(length: 14)
    assert_equal 1.2, Therapy::Sheet.find_by!(aid_app: "trio").setting("algo/asmax").data
  end

  # ---- the date, and the same-day warning (SPEC §8.11.3) ---------------

  # ---- door two: save and monitor it (SPEC §8.11.3, §8.4.3) ------------

  def started_sheet(app = "trio")
    sign_in_running(app)
    Therapy::Sheet.current.tap { it.update!(started_on: Current.today - 30) }
  end

  def change!(key, value, monitor: false, on: nil, reason: nil)
    patch therapy_setting_path(key: key),
          params: { value: value, section: "algo", monitor: (1 if monitor),
                    reason: reason, on: on&.iso8601 }.compact
  end

  test "the sheet offers both, and both are inert until the value really moves" do
    started_sheet

    get therapy_path(section: "algo", open: "algo/asmax")

    assert_select ".th-open__save[hidden]", text: /Save and monitor it/
    assert_select ".th-open__plain[hidden]", text: "Save without monitoring"
    assert_select ".th-open__save--idle[disabled]", text: "Save and monitor it"
    assert_select ".th-open__plain--idle[disabled]", text: "Save without monitoring"
  end

  test "before tracking starts there is nothing to monitor, and one button" do
    sign_in_running("trio")

    get therapy_path(section: "algo", open: "algo/asmax")

    assert_select ".th-open__save", text: "Save"
    assert_select ".th-open__plain", false
    assert_select ".th-open__save", { text: /monitor/, count: 0 }
  end

  test "save and monitor logs the change and starts watching it" do
    started_sheet

    assert_difference [ "Experiment.count", "Therapy::Change.count" ], 1 do
      change!("algo/asmax", "140", monitor: true, reason: "the nurse suggested it")
    end

    run = Experiment.sole
    assert_equal "Autosens Max → 120 → 140%", run.text
    assert_equal "the nurse suggested it", run.note
    assert_equal "all", run.window
    assert_equal 14, run.days
    assert_equal Current.today, run.started_on
    assert_equal "therapy", run.source
    assert_equal [ Therapy::Change.last.id ], run.therapy_change_ids

    assert_equal true, flash[:experiment_started]["see_it"], "the way back to the tab that answers"
    assert_match(/Experiment started\./, flash[:experiment_started]["text"])
  end

  test "save without monitoring logs the change and starts nothing" do
    started_sheet

    assert_difference "Therapy::Change.count", 1 do
      assert_no_difference "Experiment.count" do
        change!("algo/asmax", "140")
      end
    end

    assert_nil flash[:experiment_started]
  end

  test "a schedule says how many segments moved, not all of them" do
    started_sheet

    patch therapy_setting_path(key: "therapy/basal"),
          params: { section: "therapy", monitor: 1,
                    steps: [ { t: "00:00", v: "0.85" }, { t: "06:00", v: "1.10" },
                             { t: "22:00", v: "0.70" } ] }

    assert_match(/\ABasal Rates → /, Experiment.sole.text)
    assert_match(/segments? changed|→/, Experiment.sole.text)
  end

  # `Diff.delta` says "written down as 6 U" for a first write, which after an
  # arrow reads oddly; the experiment text uses the new value alone.
  test "a first write reads as the value alone, with no arrow before an arrow" do
    sheet = started_sheet
    setting = sheet.setting("algo/asmax")
    setting.update!(data: nil, state: "blank")

    patch therapy_setting_path(key: "algo/asmax"),
          params: { value: "140", section: "algo", monitor: 1 }

    assert_equal "written_down", Therapy::Change.last.kind
    assert_equal "Autosens Max → 140%", Experiment.sole.text
    assert_not_includes Experiment.sole.text, "written down as"
  end

  test "a second change the same day joins the first rather than racing it" do
    started_sheet
    change!("algo/asmax", "140", monitor: true)
    first = Experiment.sole

    assert_no_difference "Experiment.count" do
      change!("algo/asmin", "80", monitor: true)
    end

    first.reload
    assert_equal 2, first.therapy_change_ids.length
    assert_equal "Two settings changed on #{I18n.l(Current.today, format: '%-d %B')}", first.text
    assert first.bundled?
  end

  test "the button says so before it happens" do
    started_sheet
    change!("algo/asmax", "140", monitor: true)

    get therapy_path(section: "algo", open: "algo/asmin")
    bundles = JSON.parse(css_select("[data-therapy-editor-bundles-value]").first["data-therapy-editor-bundles-value"])

    assert_equal({ Current.today.iso8601 => true }, bundles)
    assert_select "[data-therapy-editor-bundle-label-value=?]", "Save and add to today's experiment"
  end

  test "a change the next day is its own experiment" do
    started_sheet
    change!("algo/asmax", "140", monitor: true, on: Current.today - 1)

    assert_difference "Experiment.count", 1 do
      change!("algo/asmin", "80", monitor: true)
    end

    assert_equal [ Current.today - 1, Current.today ].sort,
                 Experiment.kept.running.pluck(:started_on).sort
  end

  test "a change three weeks back has its answer at once" do
    started_sheet
    backdated = Current.today - 21
    # Both stretches, so there is something to compare.
    (1..14).each { |back| seed_day(backdated - back, 250) }
    (0...14).each { |on| seed_day(backdated + on, 120) }

    perform_enqueued_jobs do
      change!("algo/asmax", "140", monitor: true, on: backdated)
    end

    run = Experiment.sole
    assert_equal backdated, run.started_on
    assert_equal "working", run.verdict
    assert_equal Current.today, run.decided_on
  end

  test "the date line and the warning only exist once tracking has started" do
    sign_in_running("trio")

    get therapy_path(section: "algo", open: "algo/asmax")
    assert_select ".th-date", 0
    assert_select ".th-warn", 0
    assert_select ".th-open__save--warn", 0

    Therapy::Sheet.current.update!(started_on: Current.today)
    get therapy_path(section: "algo", open: "algo/asmax")

    # All present, all hidden: you cannot date a change you have not made.
    assert_select ".th-date[hidden]", 1
    assert_select ".th-date", text: /Saved as today's change/
    assert_select ".th-date__link", text: "It was earlier"
    assert_select ".th-date__link", text: "Pick another day"
    assert_select ".th-warn[hidden]", 1
    # The coral one keeps the same offer and adds "anyway" (SPEC §8.11.3).
    assert_select ".th-open__save--warn[hidden]", text: /Save and monitor it anyway/
  end

  # Its own frame, so stepping months cannot take the half-typed change sheet
  # with it — and loaded with the sheet rather than lazily, because a month
  # stepped before a lazy first response lands is overwritten by it.
  test "the calendar is a frame of its own, there before it is asked for" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    get therapy_path(section: "algo", open: "algo/asmax")

    frame = css_select("turbo-frame#therapy-calendar").sole
    assert_nil frame["loading"]
    # The window rides along, as it does in every link on this page.
    assert_equal therapy_calendar_path(length: 14), frame["src"]
    assert_select ".th-cal[hidden]", 1
  end

  test "the calendar is the app's own month grid, with the future out of reach" do
    sign_in_running("trio")
    travel_to Time.utc(2026, 9, 3, 12)

    get therapy_calendar_path

    assert_response :success
    assert_select "turbo-frame#therapy-calendar", 1
    assert_select ".th-cal__month", text: "September 2026"
    assert_select ".mini-calendar__head", 7
    # A setting cannot have been changed tomorrow.
    assert_select ".mini-calendar button[disabled]", 27
    assert_select ".mini-calendar button[data-date='2026-09-03']", 1
    assert_select ".mini-calendar button[data-date='2026-09-04']", 0
    assert_select ".th-cal__today", text: "It was today after all"
    # Never the browser's own date input.
    assert_select "input[type=date]", 0
  ensure
    travel_back
  end

  test "a day carries the words the date line will show" do
    sign_in_running("trio")
    travel_to Time.utc(2026, 9, 3, 12)

    get therapy_calendar_path(cal: "2026-08")

    cell = css_select(".mini-calendar button[data-date='2026-08-14']").sole
    assert_equal "14 August 2026", cell["data-label"]
    assert_select ".th-cal__month", text: "August 2026"
  ensure
    travel_back
  end

  test "the month steppers stop at this month and stay inside the frame" do
    sign_in_running("trio")
    travel_to Time.utc(2026, 9, 3, 12)

    get therapy_calendar_path
    assert_select ".month-step[href]", 1, "only the earlier month is reachable"
    assert_select ".month-step--spent", 1

    get therapy_calendar_path(cal: "2026-08")
    assert_select ".month-step[href]", 2
    assert_select ".month-step--spent", 0
  ensure
    travel_back
  end

  test "a Sidecar user has no calendar either" do
    sign_in_running(nil)

    get therapy_calendar_path

    assert_redirected_to diary_path(length: 14)
  end

  # One line per day that already carries a change, all rendered, and the
  # editor picks the one for the day being saved.
  test "the sheet carries a warning for every day that already has a change" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today)
    sheet.entries.create!(kind: "change", setting_key: "therapy/iob",
                          setting_name: "Max IOB", changed_on: Current.today,
                          old_value: JSON.dump(0), new_value: JSON.dump(3))
    sheet.entries.create!(kind: "change", setting_key: "algo/uam",
                          setting_name: "Enable UAM", changed_on: Current.today - 2,
                          old_value: JSON.dump(false), new_value: JSON.dump(true))
    sheet.entries.create!(kind: "change", setting_key: "algo/asmin",
                          setting_name: "Autosens Min", changed_on: Current.today - 2,
                          old_value: JSON.dump(0.7), new_value: JSON.dump(0.6))
    # Starting to track is not something the user did to a setting.
    sheet.entries.create!(kind: "origin", changed_on: Current.today - 9)

    get therapy_path(section: "algo", open: "algo/asmax")

    notices = JSON.parse(css_select(".th-sheet-open").sole["data-therapy-editor-notices-value"])
    assert_equal "You changed Max IOB today. See what that does before changing more.",
                 notices[Current.today.iso8601]
    # A day that is not today says which day it was: "today" about last Tuesday
    # would be the one sentence on the page that is not true (2026-09-03).
    two_days_ago = I18n.l(Current.today - 2, format: "%-d %B %Y")
    assert_equal "You changed 2 settings on #{two_days_ago}. " \
                 "See what that does before changing more.",
                 notices[(Current.today - 2).iso8601]
    assert_not notices.key?((Current.today - 9).iso8601), "the origin is not a change"
    assert_equal Current.today.iso8601,
                 css_select(".th-sheet-open").sole["data-therapy-editor-today-value"]
  end

  test "a sheet with nothing logged carries no warnings at all" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    get therapy_path(section: "algo", open: "algo/asmax")

    assert_equal({}, JSON.parse(css_select(".th-sheet-open")
                                  .sole["data-therapy-editor-notices-value"]))
  end

  test "a backdated save is filed on the day the user chose" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today - 30)

    patch therapy_setting_path(key: "algo/smbmin"),
          params: { value: "90", on: (Current.today - 20).iso8601 }

    setting = Therapy::Sheet.current.setting("algo/smbmin")
    assert_equal Current.today - 20, setting.changed_on
    assert_equal Current.today - 20, Therapy::Sheet.current.entries.sole.changed_on
  end

  test "a day that has not happened is read as today rather than refused" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch therapy_setting_path(key: "algo/smbmin"),
          params: { value: "90", on: (Current.today + 5).iso8601 }

    assert_equal Current.today, Therapy::Sheet.current.entries.sole.changed_on
  end

  test "a date that is not a date is read as today" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch therapy_setting_path(key: "algo/smbmin"), params: { value: "90", on: "not-a-day" }

    assert_equal Current.today, Therapy::Sheet.current.entries.sole.changed_on
  end

  # ---- the timeline (SPEC §8.11.4) -------------------------------------

  def logged(sheet, key:, name:, on:, old: nil, new: nil, kind: "change", **extra)
    sheet.entries.create!({ kind: kind, setting_key: key, setting_name: name,
                            changed_on: on,
                            old_value: old.nil? ? nil : JSON.dump(old),
                            new_value: new.nil? ? nil : JSON.dump(new) }.merge(extra))
  end

  test "the whole timeline is absent until the user has started" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    logged(sheet, key: "algo/asmax", name: "Autosens Max", on: Current.today,
           old: 1.2, new: 1.3)

    get therapy_path
    assert_select ".th-log", 0
    assert_select ".section-rule", text: /Timeline/, count: 0

    sheet.update!(started_on: Current.today)
    get therapy_path

    assert_select ".th-log", 1
    assert_select ".section-rule span", text: "Timeline"
  end

  test "the timeline draws one dot per day and stacks that day's changes under it" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Date.new(2025, 12, 14))
    travel_to Time.utc(2026, 9, 3, 12)
    logged(sheet, key: "therapy/basal", name: "Basal Rates", on: Date.new(2026, 8, 3),
           old: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.9 },
                  { "t" => "23:00", "v" => 0.8 } ],
           new: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 },
                  { "t" => "23:00", "v" => 0.75 } ],
           reason: "Waking up low too often.")
    logged(sheet, key: "algo/asmax", name: "Autosens Max", on: Date.new(2026, 7, 20),
           old: 1.2, new: 1.3, reason: "Letting it lean harder.")
    logged(sheet, key: "algo/smbmin", name: "Max SMB Basal Minutes",
           on: Date.new(2026, 7, 20), old: 30, new: 90)
    logged(sheet, key: "algo/dia", name: "Duration of Insulin Action",
           on: Date.new(2025, 12, 20), old: 6, new: 7)
    logged(sheet, key: nil, name: nil, on: Date.new(2025, 12, 14), kind: "origin")

    get therapy_path

    assert_select ".th-day", 4
    assert_select ".th-dot", 4
    assert_equal [ "3 Aug", "20 Jul", "20 Dec", "14 Dec" ],
                 css_select(".th-day__date").map(&:text)
    # Two changes on one day share one dot and one date.
    assert_select ".th-day:nth-of-type(2) .th-entry", 2
    # The year hangs under the date only where it changes.
    assert_equal [ "2025" ], css_select(".th-day__year").map(&:text)
    # No stub below the last dot.
    assert_select ".th-day--linked", 3
    # And the origin's dot is a starting point rather than a change.
    assert_select ".th-day:last-of-type .th-dot--origin", 1
    assert_select ".th-dot--origin", 1
  ensure
    travel_back
  end

  # Nothing in the row holds "2 segments changed": it is worked out at render
  # time from the values the entry stored (SPEC §3.20).
  test "a delta and its lines are computed, not stored" do
    # The 24-hour clock this was written for; 12-hour is asserted below.
    sign_in_running("trio").update!(clock: "24h")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today)
    logged(sheet, key: "therapy/basal", name: "Basal Rates", on: Current.today,
           old: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.9 },
                  { "t" => "23:00", "v" => 0.8 } ],
           new: [ { "t" => "00:00", "v" => 0.7 }, { "t" => "06:00", "v" => 0.85 },
                  { "t" => "23:00", "v" => 0.75 } ])

    get therapy_path

    assert_select ".th-entry__name", text: "Basal Rates"
    assert_select ".th-entry__delta", text: "2 segments changed"
    assert_equal [ "06:00 · 0.90 → 0.85 U/hr", "23:00 · 0.80 → 0.75 U/hr" ],
                 css_select(".th-entry__line").map(&:text)

    @user.update!(clock: "12h")
    get therapy_path
    assert_equal [ "6:00 am · 0.90 → 0.85 U/hr", "11:00 pm · 0.80 → 0.75 U/hr" ],
                 css_select(".th-entry__line").map(&:text)
    # Nothing stored says any of that.
    assert_nil Therapy::Change.column_names.find { it.include?("delta") }
  end

  test "the same entry reads in mg/dL for a reader who uses mg/dL" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today)
    logged(sheet, key: "algo/hbet", name: "Half Basal Exercise Target",
           on: Current.today, old: 160, new: 140)

    get therapy_path
    assert_select ".th-entry__delta", text: "8.9 → 7.8 mmol/L"

    @user.update!(units: "mgdl")
    get therapy_path
    assert_select ".th-entry__delta", text: "160 → 140 mg/dL"
  end

  test "an entry with no reason offers to take one" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today)
    logged(sheet, key: "algo/asmax", name: "Autosens Max", on: Current.today,
           old: 1.2, new: 1.3)
    logged(sheet, key: "algo/asmin", name: "Autosens Min", on: Current.today,
           old: 0.7, new: 0.6, reason: "Trying it lower.")

    get therapy_path

    assert_select ".th-entry__why", text: "Trying it lower."
    assert_select ".th-entry__ask", text: "Add a reason"
  end

  test "the origin says what it is and what it cannot know" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Date.new(2025, 12, 14))
    logged(sheet, key: nil, name: nil, on: Date.new(2025, 12, 14), kind: "origin")

    get therapy_path

    assert_select ".th-entry__name", text: "You wrote your settings down"
    assert_select ".th-entry__sub",
                  text: "Anything before this exists only if you remember it."
    # A starting point takes no reason.
    assert_select ".th-entry__ask", 0
    assert_select ".th-entry__delta", 0
  end

  # Written by sheets started before 2026-09-11; not a line any more (§8.11.6).
  test "a legacy kept-defaults entry draws no line" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today)
    logged(sheet, key: "algo", name: "Algorithm", on: Current.today,
           kind: "kept_defaults", count: 23)

    get therapy_path

    assert_select ".th-entry__name", text: "Algorithm", count: 0
    assert_select ".th-entry__delta", text: /kept Trio's defaults/, count: 0
  end

  test "a save lands in the timeline it wrote to" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch therapy_setting_path(key: "algo/smbmin"),
          params: { value: "90", section: "algo", reason: "SMBs too timid after meals." }
    follow_redirect!

    assert_select ".th-log .th-entry__name", text: "Max SMB Basal Minutes"
    # Trio's 30, not the user's: nobody had confirmed it, and a year from now
    # nothing else on the page would say so (§8.11.4).
    assert_select ".th-entry__delta", text: "Trio's 30 → 90 min"
    assert_select ".th-entry__why", text: "SMBs too timid after meals."
    # And the row above shows the new value.
    assert_select ".th-row__value", text: "90 min"
  end

  # ---- editing the timeline in place (SPEC §8.11.4) --------------------

  def a_log(started: Current.today - 30)
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: started)
    @entry = logged(sheet, key: "algo/smbmin", name: "Max SMB Basal Minutes",
                    on: Current.today - 5, old: 30, new: 90)
    sheet
  end

  test "the reason edits in place, and Escape puts it back" do
    sign_in_running("trio")
    a_log

    get therapy_path

    assert_select ".th-entry__reason[data-controller=inline-edit]", 1
    assert_select ".th-entry__ask[data-inline-edit-target=label]", text: "Add a reason"
    field = css_select(".th-entry__edit input[name=reason]").sole
    assert_equal "keydown->inline-edit#key blur->inline-edit#commit", field["data-action"]
    # Hidden by class, not attribute: the controller toggles it and the initial
    # state has to be unambiguous.
    assert_select ".th-entry__edit.is-hidden", 1
  end

  test "a reason is written, changed and taken away again" do
    sign_in_running("trio")
    a_log

    patch therapy_change_path(@entry), params: { reason: "SMBs too timid after meals." }
    assert_redirected_to therapy_path(length: 14)
    assert_equal "SMBs too timid after meals.", @entry.reload.reason

    patch therapy_change_path(@entry), params: { reason: "Actually the other way round." }
    assert_equal "Actually the other way round.", @entry.reload.reason

    patch therapy_change_path(@entry), params: { reason: "  " }
    assert_nil @entry.reload.reason, "a reason wiped out is no reason, not an empty one"
  end

  test "the origin takes no reason and cannot be removed" do
    sign_in_running("trio")
    sheet = a_log
    logged(sheet, key: nil, name: nil, on: Current.today - 30, kind: "origin")

    get therapy_path

    origin = css_select(".th-day:last-of-type .th-entry").sole
    assert_equal 0, origin.css(".th-entry__reason").length
    assert_equal 0, origin.css(".th-entry__drop").length
    assert_select ".th-entry__sub",
                  text: "Anything before this exists only if you remember it."
  end

  # A date belongs to the whole day, not to one line.
  test "the date opens the same in-app calendar, anchored on the day it is on" do
    sign_in_running("trio")
    travel_to Time.utc(2026, 9, 3, 12)
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Date.new(2026, 1, 1))
    entry = logged(sheet, key: "algo/smbmin", name: "Max SMB Basal Minutes",
                   on: Date.new(2026, 8, 14), old: 30, new: 90)

    get therapy_path
    assert_select ".th-cal--entry", 0
    assert_equal therapy_path(length: 14, edit: "date-#{entry.id}"),
                 css_select("a.th-day__date").sole["href"]

    get therapy_path(edit: "date-#{entry.id}")

    assert_select ".th-cal--entry", 1
    # The month it already sits in, not this one.
    assert_select ".th-cal__month", text: "August 2026"
    assert_select ".mini-calendar form[action*=?]", "on=2026-08-03"
    assert_select ".th-cal__today", text: "Leave it where it was"
    # And tapping the date again closes it.
    assert_equal therapy_path(length: 14), css_select("a.th-day__date").sole["href"]
  ensure
    travel_back
  end

  test "picking a day moves every entry that shared it" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today - 60)
    was = Current.today - 5
    first = logged(sheet, key: "algo/smbmin", name: "Max SMB Basal Minutes",
                   on: was, old: 30, new: 90)
    second = logged(sheet, key: "algo/asmax", name: "Autosens Max", on: was,
                    old: 1.2, new: 1.3)
    elsewhere = logged(sheet, key: "algo/dia", name: "DIA", on: Current.today - 9,
                       old: 6, new: 7)
    wanted = Current.today - 3

    patch therapy_change_path(first), params: { on: wanted.iso8601 }

    assert_equal wanted, first.reload.changed_on
    assert_equal wanted, second.reload.changed_on, "several changes share one date"
    assert_equal Current.today - 9, elsewhere.reload.changed_on, "and other days do not move"
  end

  test "a day cannot be moved into the future" do
    sign_in_running("trio")
    a_log
    was = @entry.changed_on

    patch therapy_change_path(@entry), params: { on: (Current.today + 3).iso8601 }
    assert_equal was, @entry.reload.changed_on

    patch therapy_change_path(@entry), params: { on: "not-a-day" }
    assert_equal was, @entry.reload.changed_on
  end

  # Removing a line removes the history of a change, not the change: the sheet
  # still says what the setting is, because it still is that (D9).
  test "removing an entry leaves the setting exactly as it was" do
    sign_in_running("trio")
    a_log
    Therapy::Sheet.current.setting("algo/smbmin")
      .update!(state: "own", data: 90, changed_on: Current.today - 5)

    get therapy_path(edit: "delete-#{@entry.id}")
    assert_select ".th-entry__confirm button", text: "Remove"
    assert_select ".th-entry__confirm", text: /Remove.*Cancel/m
    # `button_to` carries the section through, so the form's action keeps it.
    assert_select ".th-entry__confirm form[action^=?]",
                  therapy_change_path(@entry.id), 1
    assert_select ".th-entry__drop", 0, "the ✕ is replaced by the question"

    delete therapy_change_path(@entry)

    assert_redirected_to therapy_path(length: 14)
    assert_equal 0, Therapy::Sheet.current.entries.count
    setting = Therapy::Sheet.current.setting("algo/smbmin")
    assert_equal 90, setting.data
    assert_equal "own", setting.state
    assert_equal Current.today - 5, setting.changed_on
  end

  test "removing the last entry leaves the timeline gone but the sheet started" do
    sign_in_running("trio")
    a_log

    delete therapy_change_path(@entry)
    follow_redirect!

    assert_select ".th-log", 0
    assert Therapy::Sheet.current.started?
  end

  # Only one of them at a time, and opening any of them closes the change sheet.
  test "opening one editor closes the change sheet and every other editor" do
    sign_in_running("trio")
    sheet = a_log
    other = logged(sheet, key: "algo/asmax", name: "Autosens Max",
                   on: Current.today - 9, old: 1.2, new: 1.3)

    get therapy_path(section: "algo", open: "algo/asmax", edit: "delete-#{@entry.id}")

    assert_select ".th-sheet-open", 0, "the change sheet closes"
    assert_select ".th-entry__confirm", 1
    assert_select ".th-cal--entry", 0

    get therapy_path(edit: "date-#{other.id}")

    assert_select ".th-cal--entry", 1
    assert_select ".th-entry__confirm", 0
  end

  test "an edit param naming nothing real opens nothing" do
    sign_in_running("trio")
    a_log

    [ "delete-999999", "nonsense", "reason-", "-#{@entry.id}" ].each do |edit|
      get therapy_path(edit: edit)

      assert_response :success
      assert_select ".th-entry__confirm", 0, edit
      assert_select ".th-cal--entry", 0, edit
    end
  end

  test "another sheet's entry cannot be touched" do
    sign_in_running("trio")
    a_log
    stray = Therapy::Sheet.create_for("loop").entries.create!(
      kind: "change", setting_key: "algo/dosing", setting_name: "Dosing Strategy",
      changed_on: Current.today
    )

    patch therapy_change_path(stray), params: { reason: "not mine" }
    assert_response :not_found

    delete therapy_change_path(stray)
    assert_response :not_found
    assert stray.reload.persisted?
  end

  test "a Sidecar user cannot edit a timeline" do
    sign_in_running("trio")
    a_log
    @user.update!(aid_app: nil, source_mode: "sidecar")

    patch therapy_change_path(@entry), params: { reason: "nope" }

    assert_redirected_to diary_path(length: 14)
    assert_nil @entry.reload.reason
  end

  # ---- presets (SPEC §8.11.5) ------------------------------------------

  def add_preset(kind:, name:, section: "adjust")
    post therapy_presets_path, params: { kind: kind, name: name, section: section }
  end

  test "each app offers exactly the kinds of preset it has" do
    sign_in_running("trio")
    get therapy_path(section: "adjust", add: "pick")
    assert_equal [ "Override", "Temp Target" ],
                 css_select(".th-add__row .chip").map(&:text)

    @user.update!(aid_app: "loop")
    get therapy_path(section: "adjust", add: "pick")
    assert_equal [ "Preset" ], css_select(".th-add__row .chip").map(&:text)

    # AndroidAPS has no presets at all: its three temp targets are fixed rows.
    @user.update!(aid_app: "androidaps")
    get therapy_path(section: "adjust", add: "pick")
    assert_select ".th-add__row", 0
    assert_select ".th-add__open", 0
  end

  test "the add flow is three steps, each a state in the URL" do
    sign_in_running("trio")

    get therapy_path(section: "adjust")
    assert_select ".th-add__open", text: "＋ Add new"
    assert_select ".th-add__row", 0

    get therapy_path(section: "adjust", add: "pick")
    assert_select ".th-add__open", 0
    assert_select ".th-add__row .chip", 2
    assert_select ".th-add__name", 0

    get therapy_path(section: "adjust", add: "temp_target")
    assert_select ".th-add__name[placeholder=?]", "Name it, like Walk"
    assert_select "input[name=kind][value=?]", "temp_target"
    assert_select ".th-add__go[value=?]", "Add it"

    get therapy_path(section: "adjust", add: "adjustment")
    assert_select ".th-add__name[placeholder=?]", "Name it, like Sleep"
  end

  test "adding a preset builds it from its template, all of it the user's own" do
    sign_in_running("trio")

    add_preset(kind: "adjustment", name: "Sleep")

    preset = Therapy::Sheet.current.presets.sole
    # It has just been named, so it arrives open.
    assert_redirected_to therapy_path(length: 14, section: "adjust", fold: "preset-#{preset.id}")
    assert_equal "Sleep", preset.name
    assert_equal "adjustment", preset.kind
    assert_equal 11, preset.settings.count
    assert preset.settings.all?(&:own?), "the user made this object, so it is all theirs"
    assert_equal 100, preset.settings.first.data

    follow_redirect!
    assert_select ".th-group__caption", text: "Override · Sleep"
    assert_select ".th-row__name", text: "Basal Rate Adjustment"
    assert_select ".th-row__value", text: "100%"
  end

  test "a preset's caption uses the app's own word for it" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    add_preset(kind: "temp_target", name: "Walk")
    get therapy_path(section: "adjust")
    assert_equal [ "Override · Sleep", "Temp Target · Walk" ],
                 css_select(".th-group__caption").map(&:text)

    @user.update!(aid_app: "loop")
    add_preset(kind: "preset", name: "Cruise")
    get therapy_path(section: "adjust")
    assert_equal [ "Preset · Cruise" ], css_select(".th-group__caption").map(&:text)
  end

  test "presets keep the order they were added in" do
    sign_in_running("trio")
    %w[Sleep Cruise Charging].each { add_preset(kind: "adjustment", name: it) }

    get therapy_path(section: "adjust")

    assert_equal [ "Override · Sleep", "Override · Cruise", "Override · Charging" ],
                 css_select(".th-group__caption").map(&:text)
  end

  # ---- setting a preset up (SPEC §8.11.5) -------------------------------
  #
  # A preset added after tracking began is being set up until the user says it
  # is done: it has never run, so filling it in changes nothing, and nothing
  # about it is logged. Done writes the one line.

  def sleep_override
    Therapy::Sheet.current.presets.sole
  end

  test "before tracking starts a preset is never being set up, and nothing is logged" do
    sign_in_running("trio")

    add_preset(kind: "adjustment", name: "Sleep")
    assert_not sleep_override.draft?
    patch therapy_setting_path(key: sleep_override.setting_key("pct")),
          params: { value: "80", section: "adjust" }
    delete therapy_preset_path(sleep_override, section: "adjust")

    assert_equal 0, Therapy::Sheet.current.entries.count
    get therapy_path(section: "adjust")
    assert_select ".th-setup", 0
  end

  test "a preset added after tracking began is being set up: plain Save, nothing logged" do
    started_sheet
    add_preset(kind: "adjustment", name: "Sleep")
    preset = sleep_override
    assert preset.draft?

    # Saving its rows is a plain save, even when a hand-made request asks to monitor.
    patch therapy_setting_path(key: preset.setting_key("pct")),
          params: { value: "80", section: "adjust", monitor: "1" }
    patch therapy_setting_path(key: preset.setting_key("dur")),
          params: { value: "420", section: "adjust" }
    assert_equal 80, Therapy::Sheet.current.setting(preset.setting_key("pct")).data
    assert_equal 0, Therapy::Sheet.current.entries.count
    assert_equal 0, Experiment.count

    # Shut, the group says it is being set up beside its summary. Open, the rows
    # carry the values, so it says only that, and the one button that builds it
    # has no sentence beside it.
    get therapy_path(section: "adjust")
    assert_select ".th-group__note", text: /\ASetting up · /
    get therapy_path(section: "adjust", fold: "preset-#{preset.id}")
    assert_select ".th-group__note", text: "Setting up"
    assert_select ".th-setup button", text: "Create Override"
    assert_select ".th-setup", text: "Create Override"

    # And a row of it opens onto a single Save: no monitor, no reason, no date.
    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", open: preset.setting_key("pct"))
    assert_select ".th-open__save", text: "Save", count: 2
    assert_select ".th-open__save", text: /monitor/, count: 0
    assert_select ".th-open__plain", 0
    assert_select ".th-open__why", 0
  end

  test "Done writes one line, and from then on the preset is one of the settings" do
    started_sheet
    add_preset(kind: "adjustment", name: "Sleep")
    preset = sleep_override
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }

    patch finish_therapy_preset_path(preset, section: "adjust")

    assert_not preset.reload.draft?
    entry = Therapy::Sheet.current.entries.sole
    assert_equal "preset_added", entry.kind
    assert_equal "Override · Sleep", entry.group_name
    assert_equal Current.today, entry.changed_on

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}")
    assert_select ".th-setup", 0
    # Open, a finished override says nothing beside its name: the rows below
    # have the numbers. Shut, the summary is back.
    assert_select ".th-group__note", text: "", count: 1
    get therapy_path(section: "adjust")
    assert_select ".th-group__note", text: /\A80%/

    # The timeline says which preset, above, and what happened to it.
    assert_select ".th-entry__group", text: "Override · Sleep"
    assert_select ".th-entry__name", text: "Added"

    # Changing it now is a change like any other: logged, and it can be monitored.
    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", open: preset.setting_key("pct"))
    assert_select ".th-open__save[hidden]", text: /Save and monitor it/
    patch therapy_setting_path(key: preset.setting_key("pct")),
          params: { value: "70", section: "adjust", monitor: "1" }
    assert_equal [ "preset_added", "change" ], Therapy::Sheet.current.entries.reorder(:id).pluck(:kind)
    assert_equal 1, Experiment.where(source: "therapy").count
  end

  test "the same-day notice says a preset was added, not changed" do
    started_sheet
    add_preset(kind: "adjustment", name: "Sleep")
    patch finish_therapy_preset_path(sleep_override, section: "adjust")

    get therapy_path(section: "algo", open: "algo/asmax")

    notices = JSON.parse(css_select("[data-controller=therapy-editor]").first["data-therapy-editor-notices-value"])
    assert_equal "You added Override · Sleep today. See what that does before changing more.",
                 notices[Current.today.iso8601]
  end

  # ---- which preset a line is about (SPEC §8.11.4) ----------------------

  def finished(kind, name)
    add_preset(kind: kind, name: name)
    preset = Therapy::Sheet.current.presets.ordered.last
    patch finish_therapy_preset_path(preset, section: "adjust")
    preset
  end

  test "a change to a preset's row says which preset, above the line, and a global one does not" do
    started_sheet
    sleep_preset = finished("adjustment", "Sleep")
    workout = finished("adjustment", "Workout")

    patch therapy_setting_path(key: sleep_preset.setting_key("pct")), params: { value: "80", section: "adjust" }
    patch therapy_setting_path(key: workout.setting_key("pct")), params: { value: "70", section: "adjust" }
    patch therapy_setting_path(key: "algo/asmax"), params: { value: "140", section: "algo" }

    changes = Therapy::Sheet.current.entries.where(kind: "change").reorder(:id)
    assert_equal [ "Override · Sleep", "Override · Workout", nil ], changes.map(&:group_name)

    get therapy_path
    # Two overrides with a row of the same name cannot be confused: each line is
    # under its own preset's name. Newest first: Workout's change, Sleep's,
    # then the two "Added" lines.
    assert_equal [ "Override · Workout", "Override · Sleep", "Override · Workout", "Override · Sleep" ],
                 css_select(".th-entry__group").map(&:text)
    entry = css_select(".th-entry").find { it.text.include?("100 → 80%") }
    assert_equal "Override · Sleep", entry.at_css(".th-entry__group").text
    assert_equal "Basal Rate Adjustment", entry.at_css(".th-entry__name").text
    asmax = css_select(".th-entry").find { it.text.include?("Autosens Max") }
    assert_nil asmax.at_css(".th-entry__group"), "a setting of the app's own has no label"
  end

  # ---- several changes to one preset on one day (SPEC §8.11.4) -----------

  def cluster_key_for(preset, day = Current.today) = "#{day.iso8601}-#{preset.id}"

  test "two changes to one override on one day fold into one line that says how many and which" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("target")),
          params: { value: "5.5", on: "1", section: "adjust" }

    get therapy_path

    assert_select ".th-cluster", 1
    assert_select ".th-cluster__head .th-entry__group", text: "Override · Sleep"
    assert_select ".th-cluster__head .th-entry__name", text: "2 changes"
    assert_select ".th-cluster__names", text: "Override Target, Basal Rate Adjustment"
    # Shut, the lines are not on the page. "Added" is not a change: it stays a line.
    assert_select ".th-cluster__rows", 0
    assert_select ".th-entry__delta", 0
    assert_select ".th-entry__name", text: "Added"
    assert_select ".th-cluster .th-entry", 0
  end

  test "an opened group lists its lines under one label, each with its own reason" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("target")),
          params: { value: "5.5", on: "1", section: "adjust" }

    get therapy_path(cluster: cluster_key_for(preset))

    assert_select ".th-cluster.is-open"
    assert_select ".th-cluster__names", 0
    assert_select ".th-cluster__rows .th-entry", 2
    assert_select ".th-cluster__rows .th-entry .th-entry__group", 0, "the label is said once, above"
    assert_select ".th-cluster__rows .th-entry__ask", text: "Add a reason", count: 2
    # The way back shuts it.
    assert_select ".th-cluster__head[href]" do |links|
      assert_no_match(/cluster=/, links.first["href"])
    end
  end

  test "one change to an override is a line, not a group" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }

    get therapy_path

    assert_select ".th-cluster", 0
    assert_select ".th-entry__delta", text: "100 → 80%"
  end

  test "a group is made of one override's changes on one day, and of nothing else" do
    started_sheet
    sleep_preset = finished("adjustment", "Sleep")
    walk = finished("temp_target", "Walk")
    [ [ sleep_preset, "pct", "80" ], [ sleep_preset, "pct", "70" ],
      [ walk, "tgt", "7.0" ], [ walk, "dur", "90" ] ].each do |preset, row, value|
      patch therapy_setting_path(key: preset.setting_key(row)), params: { value: value, section: "adjust" }
    end
    # Two of the app's own settings on the same day never fold: they have no label.
    patch therapy_setting_path(key: "algo/asmax"), params: { value: "140", section: "algo" }
    patch therapy_setting_path(key: "algo/asmin"), params: { value: "80", section: "algo" }

    get therapy_path

    assert_equal [ "Override · Sleep", "Temp Target · Walk" ].sort,
                 css_select(".th-cluster__head .th-entry__group").map(&:text).sort
    assert_equal [ "2 changes" ] * 2, css_select(".th-cluster__head .th-entry__name").map(&:text)
    assert_select ".th-entry__name", text: "Autosens Max"
    assert_select ".th-entry__name", text: "Autosens Min"

    # The same two changes to Sleep on different days are two lines.
    Therapy::Sheet.current.entries.where(setting_key: sleep_preset.setting_key("pct"))
                  .order(:id).first.update!(changed_on: Current.today - 1)
    get therapy_path
    assert_equal [ "Temp Target · Walk" ], css_select(".th-cluster__head .th-entry__group").map(&:text)
  end

  test "a setting changed three times in a group is named once" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    %w[80 70 60].each do |value|
      patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: value, section: "adjust" }
    end

    get therapy_path

    assert_select ".th-cluster__head .th-entry__name", text: "3 changes"
    assert_select ".th-cluster__names", text: "Basal Rate Adjustment"
  end

  test "a line being removed opens its group, and a reason saved inside one keeps it open" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("target")),
          params: { value: "5.5", on: "1", section: "adjust" }
    change = Therapy::Sheet.current.entries.where(kind: "change").reorder(:id).first
    key = cluster_key_for(preset)

    get therapy_path(edit: "delete-#{change.id}")
    assert_select ".th-cluster.is-open .th-entry__confirm"

    # Every way out of a line carries the group's key, so it stays open.
    get therapy_path(cluster: key)
    assert_select ".th-cluster__rows form[action*='cluster=#{key}']", minimum: 2
    assert_select ".th-cluster__rows a.th-entry__drop[href*='cluster=#{key}']", 2

    patch therapy_change_path(change, section: "adjust", cluster: key), params: { reason: "Night lows" }
    assert_redirected_to therapy_path(section: "adjust", cluster: key)
    assert_equal "Night lows", change.reload.reason
  end

  test "a line keeps its preset's name when the preset is taken away" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }
    delete therapy_preset_path(preset, section: "adjust")

    get therapy_path

    assert_equal [ "Override · Sleep" ] * 3, css_select(".th-entry__group").map(&:text)
    assert_select ".th-entry__delta", text: "100 → 80%"
  end

  test "monitoring a preset's row names the preset in the experiment" do
    started_sheet
    preset = finished("adjustment", "Sleep")

    patch therapy_setting_path(key: preset.setting_key("pct")),
          params: { value: "80", section: "adjust", monitor: "1" }

    assert_equal "Basal Rate Adjustment in Override · Sleep → 100 → 80%",
                 Experiment.where(source: "therapy").sole.text
  end

  test "the same-day notice names the preset a row belongs to" do
    started_sheet
    preset = finished("adjustment", "Sleep")
    Therapy::Sheet.current.entries.destroy_all
    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }

    get therapy_path(section: "algo", open: "algo/asmax")

    notices = JSON.parse(css_select("[data-controller=therapy-editor]").first["data-therapy-editor-notices-value"])
    assert_equal "You changed Basal Rate Adjustment in Override · Sleep today. See what that does before changing more.",
                 notices[Current.today.iso8601]
  end

  test "the button that builds a preset is named for what it builds" do
    started_sheet
    add_preset(kind: "temp_target", name: "Walk")
    preset = Therapy::Sheet.current.presets.sole

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}")

    assert_select ".th-setup button", text: "Create Temp Target"
  end

  test "Loop's preset builds with a button that says Create Preset" do
    sign_in_running("loop")
    Therapy::Sheet.current.update!(started_on: Current.today - 30)
    add_preset(kind: "preset", name: "Cruise")
    preset = Therapy::Sheet.current.presets.sole

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}")

    assert_select ".th-setup button", text: "Create Preset"
  end

  test "another preset is not offered while one is being set up" do
    started_sheet
    add_preset(kind: "adjustment", name: "Sleep")
    preset = sleep_override

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}")
    assert_select ".th-add", 0
    assert_select ".th-add__open", 0

    # Created, it is one of the settings and the way to add another is back.
    patch finish_therapy_preset_path(preset, section: "adjust")
    get therapy_path(section: "adjust")
    assert_select ".th-add__open", text: "＋ Add new"

    # Thrown away, the same.
    add_preset(kind: "temp_target", name: "Walk")
    get therapy_path(section: "adjust")
    assert_select ".th-add__open", 0
    delete therapy_preset_path(Therapy::Sheet.current.presets.ordered.last, section: "adjust")
    get therapy_path(section: "adjust")
    assert_select ".th-add__open", text: "＋ Add new"
  end

  test "Done twice does not write a second line" do
    started_sheet
    add_preset(kind: "adjustment", name: "Sleep")

    2.times { patch finish_therapy_preset_path(sleep_override, section: "adjust") }

    assert_equal 1, Therapy::Sheet.current.entries.count
  end

  test "taking away a finished preset writes a line, and throwing away one being set up writes none" do
    started_sheet
    add_preset(kind: "adjustment", name: "Sleep")
    delete therapy_preset_path(sleep_override, section: "adjust")
    assert_equal 0, Therapy::Sheet.current.entries.count, "never reached the timeline"

    add_preset(kind: "temp_target", name: "Walk")
    patch finish_therapy_preset_path(sleep_override, section: "adjust")
    delete therapy_preset_path(sleep_override, section: "adjust")

    assert_equal 0, Therapy::Sheet.current.presets.count
    assert_equal [ "preset_added", "preset_removed" ], Therapy::Sheet.current.entries.reorder(:id).pluck(:kind)
    assert_equal [ "Temp Target · Walk" ], Therapy::Sheet.current.entries.pluck(:group_name).uniq

    get therapy_path(section: "adjust")
    assert_select ".th-entry__group", text: "Temp Target · Walk", count: 2
    assert_select ".th-entry__name", text: "Removed"
  end

  test "a preset that was already there when this arrived is one of the settings" do
    started_sheet
    preset = Therapy::Sheet.current.presets.create!(kind: "adjustment", name: "Sleep")
    Therapy::Seed.fill_preset(preset)

    patch therapy_setting_path(key: preset.setting_key("pct")), params: { value: "80", section: "adjust" }

    assert_equal [ "change" ], Therapy::Sheet.current.entries.pluck(:kind)
  end

  test "removing a preset asks first, on a row that does not move" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole

    get therapy_path(section: "adjust")
    assert_select ".th-group__drop", 1
    assert_select ".th-group__confirm", 0

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", edit: "preset-#{preset.id}")
    assert_select ".th-group__drop", 0
    assert_select ".th-group__confirm button", text: "Remove"
    assert_select ".th-group__confirm a[href*=?]", "fold=preset-#{preset.id}", text: "Cancel"
    assert_select ".th-group__confirm form[action^=?]", therapy_preset_path(preset)
    # Its rows are still there while the question stands.
    assert_select ".th-row__name", text: "Basal Rate Adjustment"
  end

  test "removing a preset takes its rows and leaves the rest of the sheet" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    add_preset(kind: "temp_target", name: "Walk")
    sheet = Therapy::Sheet.current
    # `name` is encrypted non-deterministically, so it is never a query.
    sleep_preset = sheet.presets.find { it.name == "Sleep" }

    delete therapy_preset_path(sleep_preset, section: "adjust")

    assert_redirected_to therapy_path(length: 14, section: "adjust")
    assert_equal [ "Walk" ], sheet.presets.reload.map(&:name)
    assert_equal 0, sheet.settings.where(therapy_preset_id: sleep_preset.id).count
    # And the tree's own rows are untouched.
    assert_equal 64, sheet.settings.where(therapy_preset_id: nil).count
    assert_equal 1.2, sheet.setting("algo/asmax").data
  end

  # A preset's rows are ordinary settings, so they edit through the same sheet.
  test "a preset's row opens the change sheet and saves like any other" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole
    key = preset.setting_key("pct")

    get therapy_path(section: "adjust", open: key)
    assert_select ".th-open__name", text: "Basal Rate Adjustment"
    assert_select ".th-step__input[value=?]", "100"
    assert_select "input[type=hidden][name=fold][value=?]", "preset-#{preset.id}"

    patch therapy_setting_path(key: key),
          params: { value: "80", section: "adjust", fold: "preset-#{preset.id}" }

    assert_equal 80, Therapy::Sheet.current.setting(key).data
    follow_redirect!
    assert_select ".th-row__value", text: "80%"
  end

  test "a preset's boolnum and enum rows carry their own editors" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole

    get therapy_path(section: "adjust", open: preset.setting_key("target"))
    assert_select ".th-open__boolnum", 1

    # Trio's own four answers, less the one it already has, and no `Other…`
    # for a list that is the app's to give.
    get therapy_path(section: "adjust", open: preset.setting_key("isfcr"))
    assert_select ".th-open__chips .chip", 3
    assert_select ".th-open__chips .chip", text: "ISF"
    assert_select ".th-open__chips .chip", text: "Other…", count: 0

    # From and To of a scheduled SMB pause are whole hours, in the reader's clock.
    Therapy::Sheet.current.setting(preset.setting_key("smb")).update!(data: "Disable on Schedule")
    get therapy_path(section: "adjust", open: preset.setting_key("smbfrom"))
    assert_select "select[name=value] option", 24
    assert_select "select[name=value] option[value='13']", text: "1 pm"
    @user.update!(clock: "24h")
    get therapy_path(section: "adjust", open: preset.setting_key("smbfrom"))
    assert_select "select[name=value] option[value='13']", text: "13:00"
  end

  test "an adjustment's duration and pause hours save and read the way Trio writes them" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole
    values = ->(id) { Therapy::Sheet.current.setting(preset.setting_key(id)).data }

    patch therapy_setting_path(key: preset.setting_key("dur")), params: { value: "90", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("smb")),
          params: { value: "Disable on Schedule", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("smbfrom")), params: { value: "22", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("indef")), params: { value: "", section: "adjust" }

    assert_equal [ 90, "Disable on Schedule", 22 ], [ values.("dur"), values.("smb"), values.("smbfrom") ]

    # Two boxes, hours and minutes, and the one field that is submitted: the
    # length in minutes, with the row's own bounds (SPEC §8.11.3).
    get therapy_path(section: "adjust", fold: "preset-#{preset.id}", open: preset.setting_key("dur"))
    assert_select ".th-duration .th-step__input[value='1']", 1
    assert_select ".th-duration .th-step__input[value='30']", 1
    assert_select ".th-duration .th-step__unit", text: "hr"
    assert_select ".th-duration .th-step__unit", text: "min"
    assert_select ".th-duration input[name=value][value='90'][step='5'][min='5'][max='1435']", 1
    assert_select ".th-duration input:not([name])", 2

    get therapy_path(section: "adjust", fold: "preset-#{preset.id}")
    assert_equal "1 h 30 m", row_values["Duration"]
    assert_equal "10 pm", row_values["Disable SMBs From"]
    assert_equal "Disable on Schedule", row_values["Disable SMBs"]
    assert_equal "Off", row_values["Enable Indefinitely"]
  end

  test "a closed list refuses a typed answer, and a bad hour is not saved" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole

    patch therapy_setting_path(key: preset.setting_key("isfcr")),
          params: { value: "__other__", other: "Everything", section: "adjust" }
    patch therapy_setting_path(key: preset.setting_key("smbto")), params: { value: "24", section: "adjust" }

    assert_equal "ISF/CR", Therapy::Sheet.current.setting(preset.setting_key("isfcr")).data
    assert_equal 0, Therapy::Sheet.current.setting(preset.setting_key("smbto")).data
  end

  test "the section says None yet until there is one, and then says nothing" do
    sign_in_running("trio")

    get therapy_path
    assert_select ".th-section__count", text: /None yet/

    add_preset(kind: "temp_target", name: "Walk")
    get therapy_path

    assert_select ".th-section__count", text: /None yet/, count: 0
  end

  test "a preset with no name or an unknown kind is not made" do
    sign_in_running("trio")

    add_preset(kind: "adjustment", name: "   ")
    assert_redirected_to therapy_path(length: 14, section: "adjust", add: "adjustment")
    assert_equal 0, Therapy::Sheet.current.presets.count

    # AndroidAPS has no presets, so it cannot be talked into one — its three
    # temp targets are rows, and there is nothing else to add (§8.11.5).
    @user.update!(aid_app: "androidaps")
    add_preset(kind: "adjustment", name: "Sleep")
    add_preset(kind: "temp_target", name: "Walk")
    assert_equal 0, Therapy::Sheet.current.presets.count
    assert_redirected_to therapy_path(length: 14, section: "adjust", add: "pick")
  end

  test "another sheet's preset cannot be removed" do
    sign_in_running("trio")
    stray = Therapy::Sheet.create_for("loop").presets.create!(kind: "preset", name: "Theirs")

    delete therapy_preset_path(stray)

    assert_response :not_found
    assert stray.reload.persisted?
  end

  test "a Sidecar user can neither add nor remove a preset" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole
    @user.update!(aid_app: nil, source_mode: "sidecar")

    add_preset(kind: "adjustment", name: "Another")
    assert_redirected_to diary_path(length: 14)

    delete therapy_preset_path(preset)
    assert_redirected_to diary_path(length: 14)
    assert_equal 1, Therapy::Sheet.find_by!(aid_app: "trio").presets.count
  end

  # Exactly one thing open at a time.
  test "the add flow and a remove confirm each close the change sheet" do
    sign_in_running("trio")
    add_preset(kind: "adjustment", name: "Sleep")
    preset = Therapy::Sheet.current.presets.sole
    key = preset.setting_key("pct")

    get therapy_path(section: "adjust", open: key, add: "pick")
    assert_select ".th-sheet-open", 0
    assert_select ".th-add__row .chip", 2

    get therapy_path(section: "adjust", open: key, edit: "preset-#{preset.id}")
    assert_select ".th-sheet-open", 0
    assert_select ".th-group__confirm button", text: "Remove"
  end

  # ---- the first run (SPEC §8.11.6) ------------------------------------

  def write_down_everything(sheet)
    sheet.settings.where(key: sheet.tree.class_one_rows.map(&:key))
         .update_all(state: "own", value: nil)
  end

  # An empty Therapy page is not an empty page: class two and three are already
  # correct on a fresh install, and only these are genuinely unknown.
  test "the gate counts the rows each app ships no default for" do
    sign_in_running("trio")

    { "trio" => [ 12, 64 ], "loop" => [ 10, 15 ], "androidaps" => [ 12, 55 ] }
      .each do |app, (gate, rows)|
      @user.update!(aid_app: app)
      label = User::AID_LABELS.fetch(app)

      get therapy_path

      assert_select ".th-start__intro",
                    text: "Your pump, your targets, your settings. " \
                          "Write them down so Diaberry can track them over time."
      # The count is here and nowhere else: the note only says why the button
      # is grey, and the intro never counts at all.
      assert_select ".th-start__task",
                    text: "Just getting started? Fill in the blank #{gate} fields. " \
                          "Otherwise, copy your whole setup."
      assert_select ".th-start__note", text: "Ready when nothing is blank."
      assert_select ".th-start__go--idle[disabled]", 1
      assert_select ".th-start__form", 0, "and no way to press it"
      assert_equal rows, Therapy::Sheet.current.settings.count
    end
  end

  test "the task line counts down as rows are written down" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current

    get therapy_path
    assert_select ".th-start__task", text: /Fill in the blank 12 fields/

    sheet.setting("therapy/iob").update!(state: "own", data: 3)
    get therapy_path
    assert_select ".th-start__task", text: /Fill in the blank 11 fields/
    assert_select ".th-start__go--idle", 1

    # "the blank 1 fields" is not a sentence, and the last row is worth saying
    # out loud anyway.
    sheet.settings.where(key: sheet.tree.class_one_rows.map(&:key).drop(1))
         .update_all(state: "own")
    get therapy_path
    assert_select ".th-start__task",
                  text: "Just getting started? Fill in the last blank field. " \
                        "Otherwise, copy your whole setup."
  end

  test "at zero the note says what pressing it means and the button turns real" do
    sign_in_running("trio")
    write_down_everything(Therapy::Sheet.current)

    get therapy_path

    assert_select ".th-start__note",
                  text: "Your setup is written down. From here, Diaberry tracks what you change."
    # The one line that counts is gone: there is nothing left to count.
    assert_select ".th-start__task", 0
    assert_select ".th-start__go--idle", 0
    assert_select ".th-start__form button", text: "Start tracking changes"
  end

  test "starting writes the origin, dated today, and opens the timeline" do
    sign_in_running("trio")
    travel_to Time.utc(2026, 9, 3, 12)
    write_down_everything(Therapy::Sheet.current)

    post start_therapy_path

    assert_redirected_to therapy_path(length: 14)
    sheet = Therapy::Sheet.current
    assert_equal Date.new(2026, 9, 3), sheet.started_on
    origin = sheet.entries.sole
    assert_equal "origin", origin.kind
    assert_equal Date.new(2026, 9, 3), origin.changed_on

    follow_redirect!
    assert_select ".th-log", 1
    assert_select ".th-entry__name", text: "You wrote your settings down"
    # And the foot of the sheet now says what happens from here.
    assert_select ".th-start", 0
    assert_select ".th-intro", text: "Every change you make from here is tracked over time."
  ensure
    travel_back
  end

  # The user is recording a starting point, and a starting point with holes in
  # it is not one — so a hand-made request cannot start a sheet the page would
  # not let them.
  test "starting is refused while any of the rows is blank" do
    sign_in_running("trio")

    post start_therapy_path

    assert_redirected_to therapy_path(length: 14)
    assert_not Therapy::Sheet.current.started?
    assert_equal 0, Therapy::Sheet.current.entries.count
  end

  test "starting twice writes one origin" do
    sign_in_running("trio")
    write_down_everything(Therapy::Sheet.current)

    post start_therapy_path
    was = Therapy::Sheet.current.started_on
    travel 3.days
    post start_therapy_path

    assert_equal was, Therapy::Sheet.current.started_on
    assert_equal 1, Therapy::Sheet.current.entries.count
  ensure
    travel_back
  end

  # Colour alone is not a signal anybody has been told how to read: a row the
  # app shipped and a row the user wrote differed by one shade of ink and
  # nothing else (user report: "i cannot even recognise whats grey and whats not").
  # The row says where the number came from, in words, after the value.
  test "a row standing on a shipped value says so in words" do
    sign_in_running("trio")

    get therapy_path(section: "devices")
    assert_select ".th-row__from", 1, "one of the four devices is Trio's"
    assert_select ".th-row__from", text: "Trio's"

    # Therapy is all class one — the app ships nothing, so there is nothing to
    # label and no row carries one.
    get therapy_path(section: "therapy")
    assert_select ".th-row__from", 0
  end

  # Nothing about any of this is Trio's: the label, the timeline's "whose was
  # it" and the change sheet's hint all read the user's own app off the sheet.
  test "the label names whichever app the sheet is for" do
    sign_in_running("loop")
    sheet = Therapy::Sheet.current
    sheet.update!(started_on: Current.today)

    get therapy_path(section: "algo")
    # Two of Loop's four shipped rows live in a folded group, which is shut.
    assert_select ".th-row__from", text: "Loop's", count: 2
    assert_select ".th-row__from", text: "Trio's", count: 0

    entry = Therapy::Change.record!(sheet: sheet, key: "algo/closed", value: "1")
    assert entry.from_default?
    assert_match(/\ALoop's /, Therapy::Timeline.new(sheet, units: "mmol")
                                 .days.first.entries.first.delta)
  end

  # A label, not a task: it goes when the number becomes the user's, and not
  # before — opening a section is not somebody telling us anything.
  test "the label goes when the row is written down" do
    sign_in_running("trio")

    post therapy_section_keep_defaults_path("devices")

    get therapy_path(section: "devices")
    assert_select ".th-row__from", 0
    assert_equal "Off", Therapy::Value.format(Therapy::Sheet.current.tree.row("devices/smooth"),
                                              Therapy::Sheet.current.setting("devices/smooth").data)
  end

  # The count is a first-run nudge and nothing more. After tracking starts the
  # sheet is a record rather than a form, and a header still asking would be
  # nagging about a job with no end.
  test "the count of shipped values goes once tracking has started" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    sheet.settings.where(state: "blank").update_all(state: "own")

    get therapy_path
    assert_select ".th-section__count", text: "31 to check", count: 1

    sheet.update!(started_on: Date.current)

    get therapy_path
    # Only the preset section's "None yet" is left, which is about presets and
    # not about defaults at all.
    assert_equal [ "None yet" ], css_select(".th-section__count").map { it.text.strip }
  end

  # ---- keeping a section's defaults ------------------------------------

  test "a section with shipped values offers to confirm the lot in one tap" do
    sign_in_running("trio")

    get therapy_path(section: "algo")

    assert_select ".th-keep", text: "All 31 match"
    # Devices has one defaulted row of four, and at one the link names the row:
    # "Keep Trio's defaults for these 1" is not English, and it left the reader
    # asking which one.
    get therapy_path(section: "devices")
    assert_select ".th-keep", text: "Smooth Glucose Value matches"
    # Therapy is all class one, so there is nothing to confirm.
    get therapy_path(section: "therapy")
    assert_select ".th-keep", 0
  end

  # Everything settled before the start is the origin's one line, so confirming
  # a section logs nothing of its own (2026-09-10).
  test "keeping a section's defaults flips the rows and writes no entry" do
    sign_in_running("trio")
    travel_to Time.utc(2026, 9, 3, 12)
    sheet = Therapy::Sheet.current

    post therapy_section_keep_defaults_path("algo")

    assert_redirected_to therapy_path(length: 14, section: "algo")
    assert_equal 0, sheet.entries.count

    # Every one of them is the user's own now, and none claims a date it does
    # not have: they confirmed these values, they did not change them.
    algo = sheet.settings.where(key: sheet.tree.section("algo").rows.map(&:key))
    assert_equal 36, algo.own.count
    assert_equal 0, algo.on_defaults.count
    assert algo.all? { it.changed_on.nil? }
    # And nothing outside the section moved.
    assert_equal "default", sheet.setting("devices/smooth").state
  ensure
    travel_back
  end

  test "the offer goes once the section has been confirmed" do
    sign_in_running("trio")

    post therapy_section_keep_defaults_path("algo")
    follow_redirect!

    assert_select ".th-keep", 0
    # Algorithm has nothing left to say; Features still stands on its own.
    assert_equal [ "3 to write down", "9 to write down", "10 to check", "None yet" ],
                 css_select(".th-section__count").map { it.text.strip }
  end

  # Three sections confirmed in three taps used to be three lines above the
  # origin. The first run is one dot (2026-09-10).
  test "the timeline opens with the origin as its only line" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current

    post therapy_section_keep_defaults_path("algo")
    post therapy_section_keep_defaults_path("features")
    post therapy_section_keep_defaults_path("devices")
    follow_redirect!

    assert_select ".th-log", 0

    write_down_everything(sheet)
    post start_therapy_path
    follow_redirect!

    assert_select ".th-day", 1
    assert_select ".th-log .th-entry", 1
    assert_select ".th-log .th-entry__name", text: "You wrote your settings down"
  end

  # Sheets started before 2026-09-11 still carry one `kept_defaults` row per
  # section confirmed. The timeline skips them, and the same-day warning does
  # not count them.
  test "a legacy kept-defaults entry is neither shown nor counted" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    write_down_everything(sheet)
    post start_therapy_path
    sheet.entries.create!(kind: "kept_defaults", setting_key: "algo", setting_name: "Algorithm",
                          count: 38, changed_on: Date.current)

    get therapy_path(section: "therapy", open: "therapy/iob")

    assert_select ".th-log .th-entry", 1
    assert_select ".th-entry__name", text: "Algorithm", count: 0
    # The editor's same-day notices, rendered as data: no day carries one.
    assert_equal "{}", css_select(".th-sheet-open").sole["data-therapy-editor-notices-value"]
    assert_equal 0, sheet.entries.real_changes.count
  end

  # Once tracking has started, a default row is changed through the sheet like
  # any other — the one-tap confirmation is a first-run affordance.
  test "the offer is gone once tracking has started" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    write_down_everything(sheet)
    post start_therapy_path

    get therapy_path(section: "algo")
    assert_select ".th-keep", 0

    # And the endpoint refuses too.
    post therapy_section_keep_defaults_path("algo")
    assert_equal 1, sheet.entries.count, "only the origin"
    assert_equal 0, sheet.entries.real_changes.count
    assert_equal 36, sheet.settings.where(key: sheet.tree.section("algo").rows.map(&:key))
                        .on_defaults.count
  end

  test "keeping the defaults of a section nobody has heard of is not found" do
    sign_in_running("trio")

    post therapy_section_keep_defaults_path("nothing")

    assert_response :not_found
  end

  test "a Sidecar user can neither start nor keep defaults" do
    sign_in_running("trio")
    Therapy::Sheet.current
    @user.update!(aid_app: nil, source_mode: "sidecar")

    post start_therapy_path
    assert_redirected_to diary_path(length: 14)

    post therapy_section_keep_defaults_path("algo")
    assert_redirected_to diary_path(length: 14)
    assert_not Therapy::Sheet.find_by!(aid_app: "trio").started?
  end

  # Filling a blank row before the start is not a change: there is nothing to
  # change from, so the sheet says less and logs nothing (§8.11.3).
  test "before the start the sheet drops the reason, the date and the warning" do
    sign_in_running("trio")

    get therapy_path(section: "therapy", open: "therapy/iob")

    assert_select ".th-open__was", text: "not written down"
    assert_select ".th-open__why", 0
    assert_select ".th-date", 0
    assert_select ".th-warn", 0
    assert_select ".th-open__save--idle", text: "Save"
    assert_select ".th-open__save--warn", 0
  end

  # And after it, a default row's change says so and logs old → new.
  test "after the start a default row says it is not yours yet and logs both values" do
    sign_in_running("trio")
    sheet = Therapy::Sheet.current
    write_down_everything(sheet)
    post start_therapy_path

    get therapy_path(section: "algo", open: "algo/asmax")
    assert_select ".th-open__hint", text: "Trio's default, not yours yet"
    assert_select ".th-open__why", 1
    assert_select ".th-date", 1

    patch therapy_setting_path(key: "algo/asmax"), params: { value: "140" }

    entry = sheet.entries.first
    assert_equal "change", entry.kind
    assert_equal 1.2, entry.old_data
    assert_equal 1.4, entry.new_data
  end

  # ---- switching AID app (SPEC §8.11.8) --------------------------------

  test "switching app in Profile keeps the old sheet and opens a fresh one" do
    sign_in_running("trio")
    trio = Therapy::Sheet.current
    trio.update!(started_on: Current.today - 60)
    trio.setting("algo/asmax").update!(state: "own", data: 1.4)
    logged(trio, key: "algo/asmax", name: "Autosens Max", on: Current.today - 20,
           old: 1.2, new: 1.4)

    patch profile_path, params: { user: { aid_app: "loop" } }

    assert_redirected_to profile_path
    assert_equal "Now set up for Loop. Your old Therapy sheet is kept.",
                 flash[:notice]

    get therapy_path
    assert_select ".page-title", text: "How my Loop is set up right now"
    assert_select ".th-section", 4
    assert_select ".th-start__task", text: /Fill in the blank 10 fields/
    # The new sheet's log is written but not shown: it has not started.
    assert_select ".th-log", 0

    loop_sheet = Therapy::Sheet.find_by!(aid_app: "loop")
    assert_equal "Switched from Trio to Loop", loop_sheet.entries.sole.setting_name

    # And Trio's sheet is exactly as it was.
    assert_equal 1.4, trio.reload.setting("algo/asmax").data
    assert_equal 1, trio.entries.count
    assert trio.started?
  end

  test "the switch shows up in the new sheet's timeline once it starts" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today - 60)

    patch profile_path, params: { user: { aid_app: "loop" } }
    loop_sheet = Therapy::Sheet.find_by!(aid_app: "loop")
    loop_sheet.settings.where(key: loop_sheet.tree.class_one_rows.map(&:key))
              .update_all(state: "own")
    post start_therapy_path
    follow_redirect!

    assert_select ".th-log .th-entry__name", text: "Switched from Trio to Loop"
    assert_select ".th-entry__name", text: "You wrote your settings down"
    # Both today, so one dot, and the origin is still the last line.
    assert_select ".th-day", 1
    assert_equal "You wrote your settings down",
                 css_select(".th-entry__name").last.text
  end

  test "switching back finds the old sheet and the Therapy tab follows" do
    sign_in_running("trio")
    trio = Therapy::Sheet.current
    trio.update!(started_on: Current.today - 60)
    trio.setting("therapy/iob").update!(state: "own", data: 3)
    logged(trio, key: "therapy/iob", name: "Max IOB", on: Current.today - 20,
           kind: "written_down", new: 3)

    patch profile_path, params: { user: { aid_app: "loop" } }
    get therapy_path
    assert_select ".page-title", text: "How my Loop is set up right now"

    patch profile_path, params: { user: { aid_app: "trio" } }
    get therapy_path

    assert_select ".page-title", text: "How my Trio is set up right now"
    assert_select ".th-log .th-entry__name", text: "Max IOB"
    assert_equal 3, Therapy::Sheet.find_by!(aid_app: "trio").setting("therapy/iob").data
    assert_equal 2, Therapy::Sheet.count
  end

  test "saving Profile without touching the app writes no switch" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch profile_path, params: { user: { name: "Mia M" } }

    assert_equal 1, Therapy::Sheet.count
    assert_equal 0, Therapy::Sheet.current.entries.count
  end

  test "picking the app already running writes nothing" do
    sign_in_running("trio")
    Therapy::Sheet.current.update!(started_on: Current.today)

    patch profile_path, params: { user: { aid_app: "trio" } }

    assert_equal 1, Therapy::Sheet.count
    assert_equal 0, Therapy::Sheet.current.entries.count
  end

  # A user who never picked an app has no sheet and no tab, and picking one
  # later is a first sheet rather than a switch.
  test "a Sidecar user picking an app for the first time gets a plain new sheet" do
    sign_in_running(nil)
    assert_equal 0, Therapy::Sheet.count

    patch profile_path, params: { user: { aid_app: "androidaps" } }

    get diary_path
    assert_select ".tabs a", text: "Therapy"

    get therapy_path
    assert_response :success
    assert_select ".page-title", text: "How my AndroidAPS is set up right now"
    assert_equal 0, Therapy::Sheet.find_by!(aid_app: "androidaps").entries.count
  end

  private

  def row_values
    css_select(".th-row").to_h do |row|
      [ row.css(".th-row__name").text.strip, row.css(".th-row__value").text.strip ]
    end
  end
end
