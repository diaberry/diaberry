module PatternsHelper
  # Every control on Patterns carries the whole view state forward: the window,
  # the hidden tags, the chart mode and the weekday chips.
  def patterns_params(**overrides)
    base = {
      hide: @hidden_tags.presence,
      more: ("1" if @more_open),
      mode: (@chart&.mode unless @chart&.mode == Charts::HourByHour::DEFAULT_MODE),
      dows: (@weekdays if @weekdays && @weekdays.length < 7)
    }.compact
    @window.to_params.merge(base).merge(overrides).compact
  end

  # The time in the card's headline is one thing: "about 17 and a half hours"
  # broke after "17 and a", leaving "half hours a day." alone on the second
  # line. The words of a stretch of time are bound with no-break spaces here,
  # in the view, so the model keeps plain text for the tests and the preview.
  # The shapes are the ones `Insights::Words.duration` writes: "about 40
  # minutes", "about an hour", "about an hour and a half", "about two and a
  # half hours".
  TIME_PHRASE = /about (?:an hour(?: and a half)?|(?:\d+|[a-z]+)(?: and a half)? (?:hours|minutes))/

  def tldr_headline(text) = text.gsub(TIME_PHRASE) { it.tr(" ", "\u00a0") }

  # The card's grey line, a sentence at a time: each is a box that never breaks
  # inside itself (`.tldr__facts .s`), with a real space between them, so a
  # narrow card breaks between two sentences and not in the middle of one.
  def tldr_sentences(sentences) = safe_join(sentences.map { content_tag(:span, it, class: "s") }, " ")
end
