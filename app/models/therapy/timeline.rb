module Therapy
  # The timeline, which is the actual product (SPEC §8.11.4).
  #
  # The sheet exists so this can be written cheaply. When the user asks *"what
  # did I change before that good week"*, these lines answer.
  #
  # **Nothing here is read out of a text column.** Every delta and every
  # per-segment line is computed from the values the entry stored, through the
  # one formatter — so a change of display unit, or a fix to a piece of copy,
  # reaches an entry written a year ago (§8.11.7).
  class Timeline
    # Several changes on one day share one dot and one date, and stack under
    # it — the shape the same-day warning is designed to produce.
    Day = Struct.new(:date, :label, :year, :show_year, :origin, :spine, :entries,
                     :editing_date, :anchor, keyword_init: true) do
      # The date is edited for the whole day: picking a new one rewrites every
      # entry on it, so any one of them identifies the day to the server.
      def editing_date? = !!editing_date
      def show_year? = !!show_year
      def origin? = !!origin
      # Each day draws its own segment from its dot to the next, so the line is
      # continuous with no stub above the first dot or below the last.
      def spine? = !!spine
    end

    Entry = Struct.new(:id, :name, :delta, :lines, :reason, :kind, :editing, :group,
                       keyword_init: true) do
      # Which override, temp target or preset the line is about, said above it
      # in the sheet's own group caption — so a line about Sleep's duration
      # cannot be read as one about the app's (SPEC §8.11.4).
      def group? = group.present?
      def delta? = delta.present?
      def lines? = lines.present?
      def reason? = reason.present?
      def origin? = kind == "origin"
      # The delete confirmation is open on this entry; opening it closes the
      # change sheet (§8.11.4).
      def confirming_delete? = editing == "delete"
    end

    attr_reader :sheet, :units

    def initialize(sheet, units: nil, params: {}, today: Current.today)
      @sheet = sheet
      @units = units || Current.user&.units
      @params = params
      @today = today
      @tree = sheet.tree
    end

    # Hidden entirely until the user has started: before that nothing is
    # logged, and a timeline with nothing in it is not a timeline (§8.11.6).
    def any? = sheet.started? && entries.any?

    def days = @days ||= build_days

    # The day whose date is being edited, if any. Only one at a time.
    def editing_day = days.find(&:editing_date?)

    # The month grid for that day, opening on the month it already sits in.
    def date_picker
      day = editing_day
      return nil if day.nil?

      DatePicker.new(params: @params, today: @today, anchor: day.date)
    end

    private

    def entries = @entries ||= sheet.entries.shown.to_a

    def build_days
      grouped = entries.group_by(&:changed_on).sort_by { |date, _| date }.reverse
      previous_year = nil

      grouped.each_with_index.map do |(date, rows), index|
        year = date.year
        # The year hangs under the date only when it differs from the day
        # above; on the first day, only when it is not this year.
        show = index.zero? ? year != @today.year : year != previous_year
        previous_year = year

        ordered_rows = ordered(rows)
        Day.new(date: date, label: I18n.l(date, format: "%-d %b"), year: year.to_s,
                show_year: show, origin: rows.any? { it.kind == "origin" },
                spine: index < grouped.length - 1,
                anchor: ordered_rows.first.id,
                editing_date: ordered_rows.any? { editing(it) == "date" },
                entries: ordered_rows.map { entry_for(it) })
      end
    end

    # Newest write first within a day, except the origin, which is always the
    # last line of the whole timeline: it is where the record starts, and a
    # change made the same day sits above it.
    def ordered(rows)
      rows.partition { !it.origin? }.flatten
    end

    def entry_for(change)
      Entry.new(id: change.id, kind: change.kind, reason: change.reason,
                name: name_for(change), delta: delta_for(change), lines: lines_for(change),
                editing: editing(change), group: change.group_name)
    end

    # `?edit=reason-7`, `date-7`, `delete-7` — one param, self-describing, and
    # read by the sheet too: any of them closes it.
    def editing(change)
      what, id = @params[:edit].to_s.split("-", 2)
      return nil unless id.to_i == change.id && %w[reason date delete].include?(what)
      what
    end

    def name_for(change)
      return "You wrote your settings down" if change.origin?
      # The preset is the label above, so the line itself says what happened to it.
      return change.kind == "preset_added" ? "Added" : "Removed" if change.preset_line?
      change.setting_name.presence || change.setting_key.to_s
    end

    # The one line beside the name.
    def delta_for(change)
      return nil if change.origin? || change.preset_line?
      # "Switched from Trio to Loop" is the whole of what it says.
      return nil if change.kind == "app_switched"

      row = row_for(change)
      return nil if row.nil?

      Diff.delta(row, change.old_data, change.new_data, units: units,
                 first_write: change.first_write?,
                 shipped: (sheet.label if change.from_default?))
    end

    def lines_for(change)
      row = row_for(change)
      return [] if row.nil? || change.origin? || change.preset_line?

      Diff.lines(row, change.old_data, change.new_data, units: units)
    end

    # The row the entry was about. Usually a plain tree lookup; for a preset's
    # row it is the template's, found by id — and a preset the user has since
    # removed is exactly why the log keeps its own copy of the name. Where even
    # that fails the entry still says *what* changed, and simply does not
    # claim to know how the numbers read.
    def row_for(change)
      @rows ||= {}
      key = change.setting_key
      return nil if key.blank?

      @rows.fetch(key) { @rows[key] = @tree.row(key) || preset_row(key) }
    end

    def preset_row(key)
      return nil unless key.start_with?("preset:")

      id = key.split("/").last
      @tree.preset_templates.flat_map(&:rows).find { it.id == id }
    end
  end
end
