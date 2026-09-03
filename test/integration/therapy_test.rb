require "test_helper"

# The sheet the user keeps by hand of the settings their loop runs on
# (SPEC §8.11, §8.11.2).
class TherapyTest < ActionDispatch::IntegrationTest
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

    { "trio" => 5, "loop" => 4, "androidaps" => 6 }.each do |app, count|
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

    assert_equal [ "Devices", "Therapy Settings", "Dosing and algorithm", "Presets" ],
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
    assert_equal [ "3 to write down", "9 to write down", "At Trio's defaults",
                   "At Trio's defaults", "None yet" ], counts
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

    assert_equal "At Trio's defaults", css_select(".th-section__count").first.text.strip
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

  test "the two settings that only apply when a toggle is on are indented" do
    sign_in_running("trio")

    get therapy_path(section: "algo")

    child = css_select(".th-row--child .th-row__name").map(&:text)
    assert_includes child, "High Glucose Target"
    assert_includes child, "Sigmoid or Logarithmic"
    assert_includes child, "Adjustment Factor"
    assert_not_includes child, "Enable SMB With High Glucose", "the toggle is not a child"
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
    assert_equal "1.2", values["Autosens Max"]
    assert_equal "Off", values["Enable UAM"]
    assert_equal "30 min", values["Max SMB Basal Minutes"]
    assert_equal "20%", values["Max Allowed Glucose Rise for SMB"]
    assert_equal "8.9 mmol/L", values["Half Basal Exercise Target"]
    assert_equal "Rapid-Acting", values["Insulin curve"]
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

    assert_equal "0.70–0.90 U/h  |  6 segments", row_values["Basal Rates"]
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

    assert_equal [ "Adjustment · Sleep", "Temp Target · Walk" ],
                 css_select(".th-group__caption").map(&:text)
    assert_select ".th-section.is-open .th-row", 8
    assert_equal "100%", row_values["Percentage of insulin needs"]
    assert_select ".th-section__count", text: /None yet/, count: 0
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

  private

  def row_values
    css_select(".th-row").to_h do |row|
      [ row.css(".th-row__name").text.strip, row.css(".th-row__value").text.strip ]
    end
  end
end
