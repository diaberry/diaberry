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
                         :keep_label, :preset_kinds, keyword_init: true) do
      def open? = !!open
      def note? = note.present?
      def count? = count.present?
      # A section holding the app's shipped defaults offers to confirm the lot
      # in one tap rather than making the user open twenty-three rows. A
      # first-run affordance only: once tracking has started, a default row is
      # changed through the sheet like any other.
      def offer_defaults? = keep_label.present?
      def presets? = preset_kinds.any?
      # A preset in it is still being set up. Another is not offered until that
      # one is created or thrown away: one thing at a time (§8.11.5).
      def setting_up? = groups.any? { it.preset&.draft? }
    end

    Group = Struct.new(:key, :caption, :note, :fold, :open, :rows, :preset, :removing,
                       keyword_init: true) do
      def fold? = !!fold
      def open? = !fold? || !!open
      def captioned? = caption.present?
      def preset? = preset.present?
      # What the caption row says beside the caret. A shut preset gives its
      # summary, so a list of them reads without opening any; an open one has
      # every value in the rows under it, so it says only what the rows cannot:
      # that it is still being set up (§8.11.5).
      def shown_note
        return note unless preset? && open?

        "Setting up" if preset.draft?
      end
      # The caption row holds a fixed height and the confirm's buttons are
      # smaller than it, so nothing below moves when the question appears.
      def confirming_remove? = !!removing
    end

    Line = Struct.new(:key, :name, :value, :brief, :bare, :state, :child, :row, :setting, :open,
                      keyword_init: true) do
      def child? = !!child
      def blank? = state == "blank"
      # Standing on a value the app shipped rather than one the user wrote.
      # The row says so in words — a shade of ink is not a signal anybody has
      # been told how to read (§8.11.2).
      def shipped? = state == "default"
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

    # The folded group a setting sits in, if it sits in one: what a row's tap,
    # a Cancel and a Save carry so the group they came from is still open when
    # the page comes back. A preset is its own group. Without it, opening a row
    # inside a fold shut the fold and the editor vanished with it.
    def fold_of(setting_key)
      preset_id = setting_key[/\Apreset:(\d+)\//, 1]
      return "preset-#{preset_id}" if preset_id

      @fold_keys ||= tree.groups.select(&:fold?)
                         .flat_map { |group| group.rows.map { [ it.key, group.key ] } }.to_h
      @fold_keys[setting_key]
    end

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

    # Whether saving this row writes a timeline line, and so whether the sheet
    # offers a reason, a date and a monitor button. Not while tracking has not
    # begun, and not for a row of a preset that is still being set up: it has
    # never run, so filling it in changes nothing (SPEC §8.11.5).
    def logging?(line) = started? && !line.setting&.preset&.draft?

    # The Loop and AndroidAPS "this list is in beta" notice, which sits under the
    # start box (SPEC §8.11.9). Never shown on a Trio sheet.
    def beta_notice = @beta_notice ||= BetaNotice.new(sheet)

    # A section none of whose rows are on the sheet is not on it: AndroidAPS's
    # Simple Mode takes the whole OpenAPS SMB screen off the phone, and a
    # header with nothing under it would say a screen exists that does not.
    def sections
      @sections ||= tree.sections.map { section_for(it) }
                        .select { it.presets? || it.groups.any? { |group| group.rows.any? } }
    end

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
      only = entries.sole if entries.one?
      # A preset added or taken away is said as that, not as a change to it.
      if only&.preset_line?
        verb = only.kind == "preset_added" ? "added" : "removed"
        return "You #{verb} #{only.setting_name} #{when_text(date)}. See what that does before changing more."
      end

      what = if only.nil?
        "#{entries.length} settings"
      elsif only.group_name.present?
        "#{only.setting_name} in #{only.group_name}"
      else
        only.setting_name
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
        keep_label: keep_label_for(defaults), preset_kinds: source.preset_kinds
      )
    end

    # The header's one slot, in this order: what the section
    # still wants, then what it is standing on, then nothing at all.
    #
    # **Both of them count, and both name a job.** The second used to read "At
    # {app}'s defaults", which is a claim about a whole section and was false
    # wherever some rows had been written down and some had not — three devices
    # the user had chosen under a header saying the lot was standard. Counting
    # them was not enough on its own either: "{n} still {app}'s" reads like a
    # complaint about the page rather than a thing to do (2026-09-12).
    #
    # "{n} to check" is what it actually is, and it is the same shape as the
    # line above it.
    #
    # **It is a nudge for the first run and nothing more.** It says "there are
    # values in here that came from the app rather than from you, have a look",
    # and it goes for good the moment tracking starts — after that the sheet is
    # a record rather than a form, and a header still asking would be nagging
    # about a job that has no end. Which row is which is on the row itself, in
    # words, for as long as it is true (§8.11.2).
    def count_for(source, groups, blanks, defaults)
      return "#{blanks} to write down" if blanks.positive?
      return "#{defaults} to check" if defaults.positive? && !started?
      return "None yet" if source.presets? && groups.empty?
      nil
    end

    # A section's worth of shipped values in one tap (§8.11.6), and the only
    # way to say "yes, mine" about a value without changing it — the change
    # sheet will not save a value that is the same as the one already there.
    #
    # At one row it names the row. "Keep {app}'s defaults for these 1" is not
    # English, and it was the reason the reader had to ask which one.
    def keep_label_for(defaults)
      return nil if started? || defaults.empty?
      return "#{defaults.sole.name} matches" if defaults.one?

      "All #{defaults.size} match"
    end

    # A preset section has no fixed rows: its groups are the objects the user
    # built (§8.11.5).
    def groups_for(source)
      return preset_groups(source) if source.presets?

      source.groups.filter_map do |group|
        rows = lines_for(group.rows, source)
        next if rows.empty?

        Group.new(key: group.captioned? ? group.key : nil, caption: group.caption,
                  note: group.note, fold: group.fold?,
                  open: open_fold == group.key || holds_open_row?(rows), rows: rows)
      end
    end

    def preset_groups(_source)
      removing = @params[:edit].to_s.delete_prefix("preset-")

      @presets.map do |preset|
        template = preset.template(tree)
        rows = lines_for(Array(template&.rows), preset, ->(id) { preset.setting_key(id) },
                         Array(template&.rows))
        key = "preset-#{preset.id}"
        # Shut until asked for: a Trio sheet with a dozen presets is a dozen
        # eleven-row cards, and the one wanted was a long scroll away.
        note = preset_summary(rows)
        note = [ "Setting up", note ].compact_blank.join(" · ") if preset.draft?
        Group.new(key: key, caption: preset.caption(tree), note: note,
                  fold: true, open: open_fold == key || holds_open_row?(rows),
                  rows: rows, preset: preset, removing: removing == preset.id.to_s)
      end
    end

    def holds_open_row?(rows) = open_row.present? && rows.any? { it.key == open_row }

    # What the shut group says for itself, so a list of presets can be read
    # without opening any of them: how much, and for how long. An adjustment
    # that runs indefinitely says so rather than naming a length it does not
    # use; any other preset says its first two answers.
    def preset_summary(rows)
      by = rows.index_by { it.key.split("/").last }
      if by["pct"] && by["indef"]
        length = by["indef"].setting&.data == false ? by["dur"].brief : "Indefinite"
        return [ by["pct"].brief, length ].join(" · ")
      end

      rows.first(2).map(&:brief).join(" · ")
    end

    def lines_in(source)
      source.presets? ? preset_groups(source).flat_map(&:rows) : lines_for(source.rows, source)
    end

    # The rows that are on the sheet right now: those whose conditions hold.
    # `scope` is every row a condition can name — the section's, or a preset's
    # template — and `key_for` turns a row id in it into the key it is saved
    # under.
    def lines_for(rows, source, key_for = ->(id) { "#{source.id}/#{id}" }, scope = source.rows)
      by_id = scope.index_by(&:id)
      rows.select { shown?(it, by_id, key_for) }.map { line_for(it, key_for.call(it.id)) }
    end

    def shown?(row, by_id, key_for)
      return true unless row.conditional?

      row.shown_when.any? do |all|
        all.all? { |id, wanted| meets?(standing(id, by_id, key_for), wanted) }
      end
    end

    # What another row holds: the saved value, or the app's own where nothing
    # has been written down. A sibling is named by its id; a row in another
    # section by `section/id`, which is already the key it is saved under.
    def standing(id, by_id, key_for)
      elsewhere = id.include?("/")
      setting = @settings[elsewhere ? id : key_for.call(id)]
      return setting.data unless setting.nil? || setting.blank?

      (elsewhere ? tree.row(id) : by_id[id])&.default
    end

    # `"Closed"` is that and nothing else; `{ not: "Disable" }` is anything but
    # it; and a list says several at once: `{ in: [...] }` is any of them,
    # `{ not: [...] }` is none of them. A row nobody has written down holds
    # nothing, which is not in any list.
    def meets?(value, wanted)
      return value == wanted unless wanted.is_a?(Hash)

      wanted.key?(:not) ? !Array(wanted[:not]).include?(value) : Array(wanted[:in]).include?(value)
    end

    def line_for(row, key)
      setting = @settings[key]
      state = setting&.state || "blank"
      Line.new(key: key, name: row.name, row: row, setting: setting,
               state: state, child: row.child?, open: open_row == key,
               value: Value.format(row, setting&.data, units: units),
               brief: Value.brief(row, setting&.data, units: units),
               # What an editor's field starts holding: the standing value in
               # the unit on screen and without its unit, or nothing at all on
               # a row nobody has written down.
               bare: (Value.bare(row, setting.data, units: units) unless state == "blank"))
    end
  end
end
