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
                         :keep_label, :legend, :preset_kinds, keyword_init: true) do
      def open? = !!open
      def note? = note.present?
      # What the grey in this section means, while it has any.
      def legend? = legend.present?
      def count? = count.present?
      # A section holding the app's shipped defaults offers to confirm the lot
      # in one tap rather than making the user open twenty-three rows. A
      # first-run affordance only: once tracking has started, a default row is
      # changed through the sheet like any other.
      def offer_defaults? = keep_label.present?
      def presets? = preset_kinds.any?
    end

    Group = Struct.new(:key, :caption, :note, :fold, :open, :rows, :preset, :removing,
                       keyword_init: true) do
      def fold? = !!fold
      def open? = !fold? || !!open
      def captioned? = caption.present?
      def preset? = preset.present?
      # The caption row holds a fixed height and the confirm's buttons are
      # smaller than it, so nothing below moves when the question appears.
      def confirming_remove? = !!removing
    end

    Line = Struct.new(:key, :name, :value, :bare, :state, :child, :row, :setting, :open,
                      keyword_init: true) do
      def child? = !!child
      def blank? = state == "blank"
      # The row whose change sheet is open. It renders in place of the row
      # rather than over it — a modal would cost a dismiss tap.
      def open? = !!open
    end

    attr_reader :sheet, :tree, :units

    def initialize(sheet, params: {}, units: nil, today: Current.today)
      @sheet = sheet
      @tree = sheet.tree
      @units = units || Current.user&.units
      @params = params
      @today = today
      @settings = sheet.settings.to_a.index_by(&:key)
      @presets = sheet.presets.to_a
    end

    # No subtitle: the section headers carry the state instead, and the page
    # never claims to know anything about the pump.
    def title = "How my #{sheet.label} is set up right now"

    def app = sheet.label

    def open_section = @params[:section].presence

    def open_fold = @params[:fold].presence

    # The row whose change sheet is open. Exactly one thing open at a time:
    # a timeline editor, a preset's remove confirm or the add flow all close it.
    def open_row
      return nil if @params[:edit].present? || @params[:add].present?
      @params[:open].presence
    end

    # The add flow, which is three steps and each is a state in the URL:
    # nothing, `pick` for the kind chips, then the kind itself for the name.
    def adding = @params[:add].presence

    def picking_kind? = adding == "pick"

    # The template being named, or nil if the add flow is not that far along.
    # Not an endless method: a trailing `if` there would guard the definition
    # rather than the body, and the method would simply never exist.
    def naming
      return nil if adding.blank?
      tree.preset_template(adding)
    end

    # Whether the timeline exists yet. Before it does, nothing is logged, so
    # the change sheet drops the reason, the date line and the warning: a
    # change to a value that was never written down is not a change.
    def started? = sheet.started?

    def sections = @sections ||= tree.sections.map { section_for(it) }

    # ---- the first run (SPEC §8.11.6) ---------------------------------

    # The rows this app ships no default for. **An empty Therapy page is not an
    # empty page**: class two and three are already correct on a fresh install,
    # and only these are genuinely unknown.
    def blank_left = @blank_left ||= sheet.blank_keys.length

    # The gate is on all of them, deliberately. The user is recording a
    # starting point, and a starting point with holes in it is not one.
    def ready_to_start? = blank_left.zero?

    # Three lines at the foot, and **the count appears in exactly one of them**.
    # The intro said the total and the note said the same total again — "12
    # settings are yours to write down", then "12 of your 12 settings still to
    # write down" — which read, on the one screen a new user meets first, as
    # the page repeating itself (2026-09-12).
    #
    # So each line has one job: the intro names what is wanted and why, the
    # task counts and tells both kinds of user what to do, and the note only
    # explains the button.
    def intro
      return "Every change you make from here is tracked over time." if started?

      "Your pump, your targets, your settings. " \
        "Write them down so Diaberry can track them over time."
    end

    # The one line that counts, and the only one that does. Gone at zero: the
    # note and the green button take over there.
    #
    # **Both kinds of user in one sentence.** The question is rhetorical: the
    # page branches on nothing and nobody answers anything before they start.
    # A fresh install really is at the app's defaults and only the blanks want
    # anything; a phone two years into looping is not, and its owner has to
    # copy the lot or the sheet's starting point is a fiction the timeline will
    # repeat forever.
    def task
      return nil if started? || ready_to_start?

      "Just getting started? #{fill_in}. Otherwise, copy your whole setup."
    end

    def start_note
      return "Your setup is written down. From here, Diaberry tracks what you change." if
        ready_to_start?

      "Ready when nothing is blank."
    end

    # The same-day warning, one line per day that already carries a change
    # (SPEC §8.11.3).
    #
    # Loop users fall into a settings doom loop: change three things, learn
    # nothing, change three more. The page pushes back **once** and never
    # blocks — it recommends, and the user decides.
    #
    # Every day's line is rendered at once and the editor picks the one for the
    # date being saved, because the alternative is asking the server on every
    # tap of the calendar, and that would take the half-typed change with it.
    # Only days that carry something have a line, so this is a handful of
    # strings on a year-old sheet.
    # The days that already carry a running experiment about a Therapy change,
    # so the save button can say it will add to it rather than start a second
    # (SPEC §8.11.3).
    def same_day_bundles
      @same_day_bundles ||= Experiment.kept.running.where(source: "therapy")
                                      .pluck(:started_on)
                                      .to_h { [ it.iso8601, true ] }
    end

    def same_day_notices
      @same_day_notices ||= sheet.entries.real_changes.group_by(&:changed_on)
                                 .to_h { |date, entries| [ date.iso8601, notice_for(date, entries) ] }
    end

    private

    # "Fill in the blank 1 fields" is not a sentence, and the last row is worth
    # saying out loud anyway.
    def fill_in
      return "Fill in the last blank field" if blank_left == 1

      "Fill in the blank #{blank_left} fields"
    end

    # "today" only when the day being saved is today. Backdating onto a busy
    # day is exactly the case this warning is for, and a line that said "today"
    # about last Tuesday would be the one sentence on the page that is not true
    # (2026-09-03).
    def notice_for(date, entries)
      what = if entries.one?
        entries.sole.setting_name
      else
        "#{entries.length} settings"
      end
      "You changed #{what} #{when_text(date)}. See what that does before changing more."
    end

    def when_text(date)
      date == @today ? "today" : "on #{I18n.l(date, format: '%-d %B %Y')}"
    end

    def section_for(source)
      rows = lines_in(source)
      blanks = rows.count(&:blank?)
      defaults = rows.select { it.state == "default" }
      groups = groups_for(source)

      Section.new(
        id: source.id, name: source.name, note: source.note,
        open: open_section == source.id, groups: groups,
        count: count_for(source, groups, blanks, defaults.size),
        count_tone: blanks.positive? ? "wanted" : "quiet",
        keep_label: keep_label_for(defaults), legend: legend_for(defaults),
        preset_kinds: source.preset_kinds
      )
    end

    # The header's one slot, in the order the design puts it: what the section
    # still wants, then what it is standing on, then nothing at all.
    #
    # **The second one counts.** It used to read "At {app}'s defaults", which
    # is a claim about the whole section and was false in every section where
    # some rows had been written down and some had not: three devices the user
    # had chosen and one still Trio's, under a header saying the lot was
    # standard (2026-09-12: "1 setting is default but why as User i
    # feel everything is default"). It says the number instead, and says it as
    # a state rather than as a task — these are the rows nobody has had to
    # think about, not nine more things to do.
    def count_for(source, groups, blanks, defaults)
      return "#{blanks} to write down" if blanks.positive?
      return "#{defaults} still #{app}'s" if defaults.positive?
      return "None yet" if source.presets? && groups.empty?
      nil
    end

    # What the grey means, said where the grey is (§8.11.2).
    #
    # A row standing on a value the app shipped draws it in `--ink-400`, a row
    # the user wrote draws it in `--ink-700`, and that was the whole of the
    # difference — so three devices somebody had chosen and one nobody had
    # touched read as four rows the same (2026-09-12: "1 setting is
    # default but why as User i feel everything is default"). Colour alone is
    # not a signal anybody has been told how to read.
    #
    # Only the open section carries it, and only while it has something to
    # explain: one section is open at a time, so it is on screen once, beside
    # the rows it is about, and gone the moment it stops being true. It is
    # drawn in the same `--ink-400` it is describing.
    def legend_for(defaults)
      return nil if defaults.empty?

      "Values in grey came with #{app} — not yours yet."
    end

    # The one tap that settles a section's worth of shipped values (§8.11.6),
    # and at one row it names the row: "these 1" is not English, and "which
    # one?" is the first thing a link that says it makes the reader ask.
    def keep_label_for(defaults)
      return nil if started? || defaults.empty?
      return "Keep #{app}'s default for #{defaults.sole.name}" if defaults.one?

      "Keep #{app}'s defaults for these #{defaults.size}"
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
      removing = @params[:edit].to_s.delete_prefix("preset-")

      @presets.map do |preset|
        template = preset.template(tree)
        rows = Array(template&.rows).map { line_for(it, preset.setting_key(it.id)) }
        Group.new(key: "preset-#{preset.id}", caption: preset.caption(tree),
                  fold: false, rows: rows, preset: preset,
                  removing: removing == preset.id.to_s)
      end
    end

    def lines_in(source)
      source.presets? ? preset_groups(source).flat_map(&:rows) : lines_for(source.rows)
    end

    def lines_for(rows) = rows.map { line_for(it, it.key) }

    def line_for(row, key)
      setting = @settings[key]
      state = setting&.state || "blank"
      Line.new(key: key, name: row.name, row: row, setting: setting,
               state: state, child: row.child?, open: open_row == key,
               value: Value.format(row, setting&.data, units: units),
               # What an editor's field starts holding: the standing value in
               # the unit on screen and without its unit, or nothing at all on
               # a row nobody has written down.
               bare: (Value.bare(row, setting.data, units: units) unless state == "blank"))
    end
  end
end
