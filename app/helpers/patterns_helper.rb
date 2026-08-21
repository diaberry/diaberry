module PatternsHelper
  # Every control on Patterns carries the whole view state forward: the window,
  # the hidden tags, the chart mode and the weekday chips.
  def patterns_params(**overrides)
    base = {
      hide: @hidden_tags.presence,
      mode: (@chart&.mode unless @chart&.mode == Charts::HourByHour::DEFAULT_MODE),
      dows: (@weekdays if @weekdays && @weekdays.length < 7)
    }.compact
    @window.to_params.merge(base).merge(overrides).compact
  end
end
