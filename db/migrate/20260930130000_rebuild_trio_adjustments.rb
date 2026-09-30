class RebuildTrioAdjustments < ActiveRecord::Migration[8.1]
  # Trio's Adjustment form asks three things differently from the sheet's first
  # draft of it, and a preset someone already saved holds the old answers:
  #
  # - **Also Inversely Change** has four answers (ISF/CR, ISF, CR, None); the
  #   draft's `isfcr` was a yes or no. Yes read as ISF/CR, no as None.
  # - **Disable SMBs** has three (Don't Disable, Disable, Disable on Schedule);
  #   the draft's `smb` was a yes or no.
  # - **Duration** is Enable Indefinitely, and if that is off a length of time.
  #   The draft's `dur` was one of six chips, "Indefinite" among them.
  #
  # Every row keeps its id, because the id is the key the value and its history
  # sit under. The row's standing value is converted here; the log is converted
  # where it can be (a yes becomes "ISF/CR"; "2 h" becomes 120) and left as
  # written where it cannot — a Duration that was "Indefinite" stays that word,
  # and reads as it was written. The rows the form gained (the SMB hours, the
  # override of the SMB and UAM minutes, Enable Indefinitely) are filled in
  # first, so the conversion has somewhere to put what it finds.
  #
  # Also brings every sheet up to the current tree, which no release had done
  # for a sheet that already existed: a row added to a tree reached only sheets
  # created afterwards.
  ISF_CR = { true => "ISF/CR", false => "None" }.freeze
  DISABLE = { true => "Disable", false => "Don't Disable" }.freeze
  CHIPS = { "30 min" => 30, "1 h" => 60, "2 h" => 120, "4 h" => 240, "8 h" => 480 }.freeze
  DEFAULT_SMB_MINUTES = 30
  DEFAULT_DURATION = 60

  def up
    sheets = Therapy::Sheet.all.to_a
    sheets.each { |sheet| Therapy::Seed.fill(sheet) }

    presets = Therapy::Preset.joins(:sheet)
                             .where(kind: "adjustment", therapy_sheets: { aid_app: "trio" }).to_a
    presets.each { |preset| convert(preset) }

    presets.each { |preset| convert_log(preset) }

    say "brought #{sheets.length} sheets up to the tree and rebuilt #{presets.length} adjustments"
  end

  # The old answers cannot be told from the new ones once a preset has been
  # edited under the new form, and nothing was lost by the way up.
  def down
    say "nothing to undo: the new answers hold everything the old ones did"
  end

  private

  def convert(preset)
    Therapy::Seed.top_up_preset(preset)
    rows = preset.settings.index_by { it.key.split("/").last }

    isfcr = rows["isfcr"]
    isfcr.update!(data: ISF_CR[isfcr.data]) if [ true, false ].include?(isfcr&.data)

    smb = rows["smb"]
    was_off = smb&.data
    smb.update!(data: DISABLE[was_off]) if [ true, false ].include?(was_off)

    # A custom SMB length that differs from Trio's own was a choice to override.
    minutes = rows["smbmin"]&.data
    if was_off == false && minutes.is_a?(Numeric) && minutes != DEFAULT_SMB_MINUTES
      rows["smbadv"]&.update!(data: true)
    end

    duration(rows["dur"], rows["indef"])
  end

  def duration(dur, indef)
    return unless dur && dur.data.is_a?(String)

    minutes = CHIPS[dur.data]
    dur.update!(data: minutes || DEFAULT_DURATION)
    indef&.update!(data: minutes.nil?)
  end

  def convert_log(preset)
    keys = %w[isfcr smb dur].index_with { preset.setting_key(it) }
    Therapy::Change.where(setting_key: keys.values).find_each do |change|
      table = { keys["isfcr"] => ISF_CR, keys["smb"] => DISABLE }[change.setting_key]
      old_data = change.old_data
      new_data = change.new_data

      if table
        change.old_data = table[old_data] if [ true, false ].include?(old_data)
        change.new_data = table[new_data] if [ true, false ].include?(new_data)
      else
        change.old_data = CHIPS[old_data] if CHIPS.key?(old_data)
        change.new_data = CHIPS[new_data] if CHIPS.key?(new_data)
      end
      change.save! if change.changed?
    end
  end
end
