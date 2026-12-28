module DiaryHelper
  # Stable ids so a tag change can replace exactly the pieces that show tags.
  def dom_id_for_cell(date) = "day-cell-#{date.iso8601}"
  def dom_id_for_dot(date) = "day-dot-#{date.iso8601}"
  def dom_id_for_day_tags(date) = "day-tags-#{date.iso8601}"

  # The params every tag form carries, so the server can rebuild the cell it
  # came from in the right window.
  def tag_form_params(date, selected: nil)
    { day: date.iso8601, selected: selected&.iso8601 }.compact.merge(@window.to_params)
  end

  # Every link inside the period dialog carries the whole draft forward.
  def dialog_params(period, **overrides)
    # Whatever else the screen is holding in its query string — the report
    # builder's sections, Patterns' weekday filter — rides along, so opening the
    # dialog does not reset the page behind it.
    # Not the way back from a day: a new period would open Time machine's month.
    request.query_parameters.symbolize_keys.except(:from, :metric, :month).merge(
      period: 1,
      length: @window.days,
      start: (@window.start_date.iso8601 unless @window.current?),
      draft_length: period.draft_length,
      draft_start: period.draft_start.iso8601,
      cal: period.calendar_month.strftime("%Y-%m")
    ).compact.merge(overrides)
  end

  # The same, for a day's "Pick a day": no draft to carry, just which month the
  # grid is showing.
  def day_dialog_params(picker, **overrides)
    day_params.merge(pick: 1, cal: picker.calendar_month.strftime("%Y-%m")).merge(overrides)
  end
end
