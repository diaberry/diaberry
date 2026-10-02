class AlignAndroidapsSheetWithAndroidaps < ActiveRecord::Migration[8.1]
  # The AndroidAPS sheet was written against a reading of AndroidAPS that did
  # not match what an AndroidAPS user holds in their hand, and a sheet already
  # saved carries the old answers:
  #
  # - **Rows that sit on another screen** are filed under the section that
  #   screen belongs to. The key is the section and the row, so a row that
  #   moved is re-keyed here, its standing value and its whole log together:
  #   Simple Mode to General, the three safety rows to Treatments safety, the
  #   low glucose suspend threshold to OpenAPS SMB, and the carb impact and
  #   the autosens limits to Absorption settings.
  # - **Devices are spelled the way Config Builder prints them**: "Dash", not
  #   "Omnipod DASH"; one "Dana-i/RS"; "xDrip+ BG"; "BYODA". A name with no
  #   single answer is left as it was written, which the sheet reads as an
  #   `Other…` the user typed. Patient type was a lowercase id and is now the
  #   word the phone shows.
  # - **The three temp targets** were presets the user could add to and remove
  #   from. The phone has three fixed slots, so each is now a duration and a
  #   target row, and a preset by one of those names is folded into its slot,
  #   history included.
  #
  # Insulin type, APS Mode and Autosens adjusts targets are no longer on the
  # tree: the first is not an AndroidAPS setting, the second is a running mode
  # and the third belongs to the AMA algorithm. They are left in the database,
  # unread, as every removed row is, and so is a temp target preset of the
  # user's own making, which the phone has no place for.
  MOVES = {
    "devices/simple" => "general/simple",
    "loop/ptype" => "safety/ptype",
    "loop/maxbolus" => "safety/maxbolus",
    "loop/maxcarbs" => "safety/maxcarbs",
    "loop/lgs" => "algo/lgs",
    "algo/ci5" => "absorb/ci5",
    "algo/asmin" => "absorb/asmin",
    "algo/asmax" => "absorb/asmax",
    "algo/asper" => "absorb/asper"
  }.freeze

  PUMPS = { "Omnipod DASH" => "Dash", "Omnipod Eros" => "Omnipod", "Dana-i" => "Dana-i/RS",
            "Dana RS" => "Dana-i/RS", "EOPatch 2" => "EOPatch2" }.freeze
  CGMS = { "xDrip+" => "xDrip+ BG", "Dexcom (BYODA)" => "BYODA", "PocTech" => "Poctech",
           "Nightscout as source" => "NSClient BG" }.freeze
  PATIENTS = { "adult" => "Adult", "teen" => "Teenage", "child" => "Child" }.freeze
  NAMES = { "devices/pump" => PUMPS, "devices/cgm" => CGMS, "safety/ptype" => PATIENTS }.freeze

  SLOTS = { "eating soon" => "eatingsoon", "activity" => "activity", "hypo" => "hypo" }.freeze
  PRESET_ROWS = %w[tgt dur].freeze

  def up
    sheet = Therapy::Sheet.find_by(aid_app: "androidaps")
    return say("no AndroidAPS sheet to align") if sheet.nil?

    MOVES.each { |from, to| move(sheet, from, to) }
    NAMES.each { |key, names| rename(sheet, key, names) }
    Therapy::Seed.fill(sheet)

    folded = sheet.presets.where(kind: "temp_target").to_a.count { fold(sheet, it) }

    say "aligned the AndroidAPS sheet, #{MOVES.length} rows moved, #{folded} temp targets folded into rows"
  end

  # The old keys and the old answers cannot be told from the new ones once a
  # sheet has been edited under the new tree, and nothing was lost by the way up.
  def down
    say "nothing to undo: the new rows hold everything the old ones did"
  end

  private

  # The setting and every entry of its log, under the new key. A row of the new
  # key that already exists was only ever a default put there by the sheet
  # filling itself, so the one the user kept replaces it.
  def move(sheet, from, to)
    return unless sheet.settings.exists?(key: from)

    sheet.settings.where(key: to).delete_all
    sheet.settings.where(key: from).update_all(key: to)
    sheet.entries.where(setting_key: from).update_all(setting_key: to)
  end

  def rename(sheet, key, names)
    setting = sheet.setting(key)
    setting.update!(data: names[setting.data]) if setting && names.key?(setting.data)

    sheet.entries.where(setting_key: key).find_each do |entry|
      entry.old_data = names[entry.old_data] if names.key?(entry.old_data)
      entry.new_data = names[entry.new_data] if names.key?(entry.new_data)
      entry.save! if entry.changed?
    end
  end

  # A preset called Eating Soon, Activity or Hypo becomes that slot's two rows,
  # keeping what the user wrote and when. The first of a name wins: a second
  # Hypo is not a slot, and stays where it is.
  def fold(sheet, preset)
    slot = SLOTS[preset.name.to_s.strip.downcase]
    return false if slot.nil? || sheet.settings.own.exists?(key: "adjust/#{slot}_tgt")

    PRESET_ROWS.each do |row|
      from = preset.setting_key(row)
      to = "adjust/#{slot}_#{row}"
      kept = preset.settings.find_by(key: from)
      target = sheet.setting(to)
      next if kept.nil? || target.nil?

      target.update!(data: kept.data, state: "own", changed_on: kept.changed_on)
      sheet.entries.where(setting_key: from).update_all(setting_key: to)
    end

    preset.destroy!
    true
  end
end
