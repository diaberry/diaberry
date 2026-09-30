module Therapy
  # Filling a sheet from its app's tree (SPEC §8.11.1, §8.11.6).
  #
  # **An empty Therapy page is not an empty page.** The loop app ships a value
  # for most of its settings, and on a fresh install those values are correct —
  # so every row that has a default starts holding it, faded, and only the rows
  # the app ships nothing for read `—`. For Trio that is 12 rows out of 59.
  #
  # Idempotent, and additive: a line added to a tree later gets its row on the
  # next call, and a row the user has already written down is never touched.
  module Seed
    class << self
      def fill(sheet)
        tree = sheet.tree
        return 0 if tree.nil?

        existing = sheet.settings.pluck(:key).to_set
        rows = tree.rows.reject { existing.include?(it.key) }
        return 0 if rows.empty?

        Setting.insert_all!(rows.map { attributes_for(sheet, it) })
        rows.length
      rescue ActiveRecord::RecordNotUnique
        0
      end

      # `fill`, and the same for every preset the user has made: a row added to
      # a preset template (Trio's Adjustment grew from six rows to eleven) has
      # to reach the presets already saved, or their sheet would show a row
      # with nothing behind it. Run on every visit to the sheet, because a tree
      # can gain a row in any release and no migration should be needed for
      # that to be safe.
      def top_up(sheet)
        fill(sheet) + sheet.presets.sum { top_up_preset(it) }
      end

      def top_up_preset(preset)
        template = preset.template
        return 0 if template.nil?

        existing = preset.settings.pluck(:key).to_set
        rows = template.rows.reject { existing.include?(preset.setting_key(it.id)) }
        return 0 if rows.empty?

        Setting.insert_all!(rows.map { own_attributes_for(preset, it) })
        rows.length
      rescue ActiveRecord::RecordNotUnique
        # Two requests arriving together; the unique index has settled it.
        0
      end

      # The presets the app itself ships, created **once**, with the sheet
      # (SPEC §8.11.5). Only AndroidAPS has any.
      #
      # Not part of `fill`, which is idempotent and additive and runs again
      # whenever a row is added to a tree: a preset the user has removed must
      # stay removed, and a second call here would bring it back.
      def ship(sheet)
        tree = sheet.tree
        return 0 if tree.nil? || tree.shipped_presets.empty?

        tree.shipped_presets.each_with_index do |shipped, index|
          preset = sheet.presets.create!(kind: shipped.kind, name: shipped.name,
                                         position: index)
          fill_preset(preset)
          apply(preset, shipped.values)
        end
        tree.shipped_presets.length
      end

      # The rows a newly added preset is built with, at their template
      # defaults and `own` from the start: the user made this object, so every
      # value in it is theirs by construction and none of it is a default
      # standing in (§8.11.5).
      def fill_preset(preset)
        template = preset.template
        return 0 if template.nil?

        rows = template.rows
        Setting.insert_all!(rows.map { own_attributes_for(preset, it) })
        rows.length
      end

      private

      # The shipped values, over the template's defaults. A row the shipped
      # preset says nothing about keeps the default `fill_preset` wrote.
      def apply(preset, values)
        return if values.empty?

        rows = preset.settings.index_by(&:key)
        values.each do |id, value|
          rows[preset.setting_key(id)]&.update!(data: value)
        end
      end

      # `insert_all` casts every value through its attribute type, and for an
      # encrypted attribute that type *is* the cipher — so the plaintext JSON
      # goes in here and lands enciphered. Encrypting it by hand first put it
      # through twice, and a read then handed back the inner envelope.
      def attributes_for(sheet, row)
        now = Time.current
        {
          therapy_sheet_id: sheet.id,
          key: row.key,
          value: row.class_one? ? nil : JSON.dump(row.default),
          state: row.class_one? ? "blank" : "default",
          created_at: now, updated_at: now
        }
      end

      def own_attributes_for(preset, row)
        now = Time.current
        {
          therapy_sheet_id: preset.therapy_sheet_id,
          therapy_preset_id: preset.id,
          key: preset.setting_key(row.id),
          value: JSON.dump(row.default),
          state: "own",
          created_at: now, updated_at: now
        }
      end
    end
  end
end
