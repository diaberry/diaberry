module Therapy
  # The Therapy sheet, arranged for its templates (SPEC §8.11.2).
  #
  # The page is one gesture repeated: tap a row, change the value, say why,
  # save. Everything here exists to put a row within one tap and to say, in the
  # section header, whether that section still wants something from the user.
  #
  # State rides in the query string the way the calendar dialogs already do, so
  # a section left open survives a save and a back button.
  class Page
    # ~55 rows on a Trio sheet, so **one section open at a time**: two open
    # made the page unreadable, and every row is still one tap away.
    Section = Struct.new(:id, :name, :note, :open, :groups, :count, :count_tone,
                         :defaults_count, :preset_kinds, keyword_init: true) do
      def open? = !!open
      def note? = note.present?
      def count? = count.present?
      # A section holding the app's shipped defaults offers to confirm the lot
      # in one tap rather than making the user open twenty-three rows.
      def offer_defaults? = defaults_count.positive?
      def presets? = preset_kinds.any?
    end

    Group = Struct.new(:key, :caption, :note, :fold, :open, :rows, :preset,
                       keyword_init: true) do
      def fold? = !!fold
      def open? = !fold? || !!open
      def captioned? = caption.present?
      def preset? = preset.present?
    end

    Line = Struct.new(:key, :name, :value, :state, :child, :row, :setting,
                      keyword_init: true) do
      def child? = !!child
      def blank? = state == "blank"
    end

    attr_reader :sheet, :tree, :units

    def initialize(sheet, params: {}, units: nil)
      @sheet = sheet
      @tree = sheet.tree
      @units = units || Current.user&.units
      @params = params
      @settings = sheet.settings.to_a.index_by(&:key)
      @presets = sheet.presets.to_a
    end

    # No subtitle: the section headers carry the state instead, and the page
    # never claims to know anything about the pump.
    def title = "How my #{sheet.label} is set up right now"

    def app = sheet.label

    def open_section = @params[:section].presence

    def open_fold = @params[:fold].presence

    def sections = @sections ||= tree.sections.map { section_for(it) }

    private

    def section_for(source)
      rows = lines_in(source)
      blanks = rows.count(&:blank?)
      defaults = rows.count { it.state == "default" }
      groups = groups_for(source)

      Section.new(
        id: source.id, name: source.name, note: source.note,
        open: open_section == source.id, groups: groups,
        count: count_for(source, groups, blanks, defaults),
        count_tone: blanks.positive? ? "wanted" : "quiet",
        defaults_count: defaults, preset_kinds: source.preset_kinds
      )
    end

    # The header's one slot, in the order the design puts it: what the section
    # still wants, then what it is standing on, then nothing at all.
    def count_for(source, groups, blanks, defaults)
      return "#{blanks} to write down" if blanks.positive?
      return "At #{app}'s defaults" if defaults.positive?
      return "None yet" if source.presets? && groups.empty?
      nil
    end

    # A preset section has no fixed rows: its groups are the objects the user
    # built (§8.11.5).
    def groups_for(source)
      return preset_groups(source) if source.presets?

      source.groups.map do |group|
        Group.new(key: group.captioned? ? group.key : nil, caption: group.caption,
                  note: group.note, fold: group.fold?,
                  open: open_fold == group.key, rows: lines_for(group.rows))
      end
    end

    def preset_groups(_source)
      @presets.map do |preset|
        template = preset.template(tree)
        rows = Array(template&.rows).map { line_for(it, preset.setting_key(it.id)) }
        Group.new(key: "preset-#{preset.id}", caption: preset.caption(tree),
                  fold: false, rows: rows, preset: preset)
      end
    end

    def lines_in(source)
      source.presets? ? preset_groups(source).flat_map(&:rows) : lines_for(source.rows)
    end

    def lines_for(rows) = rows.map { line_for(it, it.key) }

    def line_for(row, key)
      setting = @settings[key]
      Line.new(key: key, name: row.name, row: row, setting: setting,
               state: setting&.state || "blank", child: row.child?,
               value: Value.format(row, setting&.data, units: units))
    end
  end
end
