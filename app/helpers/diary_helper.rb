module DiaryHelper
  # Every link inside the period dialog carries the whole draft forward.
  def dialog_params(period, **overrides)
    {
      period: 1,
      length: @window.days,
      start: (@window.start_date.iso8601 unless @window.current?),
      draft_length: period.draft_length,
      draft_start: period.draft_start.iso8601,
      cal: period.calendar_month.strftime("%Y-%m")
    }.compact.merge(overrides)
  end
end
