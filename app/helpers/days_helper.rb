module DaysHelper
  # What a link that stays on the day page carries: the period it came with,
  # and the way back to Time machine if it was opened there (SPEC §8.3).
  def day_params = window_params.merge(@way_back&.to_params.to_h)

  # Patterns at Time machine, with the tab and month that were open. The nils
  # leave Patterns its own period, which Time machine has nothing to do with.
  def time_machine_back_path
    patterns_path(@way_back.to_params.merge(length: nil, start: nil, anchor: "time-machine"))
  end

  # The phone's way up from a day, as where, its name and its word: the Diary,
  # or Time machine if the day was opened there.
  def day_way_up(date)
    unless @way_back
      return [ diary_path(window_params.merge(selected: date.iso8601)), "Back to your diary", tag.span("Diary") ]
    end

    # "Time machine" and a long date push the avatar off a narrow phone, which
    # says "Back" instead.
    [ time_machine_back_path, t("patterns.time_machine.way_back"),
      tag.span(t("patterns.time_machine.title"), class: "day-bar__roomy") +
      tag.span(t("patterns.time_machine.back"), class: "day-bar__tight") ]
  end

  # "Today", "Yesterday", or "Tue, 18 Aug" — the labelling for
  # a single day.
  def day_label(date)
    return "Today" if date == Current.today
    return "Yesterday" if date == Current.today - 1

    suffix = date.year == Current.today.year ? "" : ", #{date.year}"
    "#{date.strftime('%a')}, #{date.day} #{Window::MONTHS[date.month - 1]}#{suffix}"
  end

  # The phone's title: "Today", "Yesterday", else the weekday. The date itself
  # is in the chip beside the Diary pill, so the title does not say it twice
  # (SPEC §8.3.7).
  def day_short_label(date)
    return "Today" if date == Current.today
    return "Yesterday" if date == Current.today - 1

    l(date, format: "%A")
  end

  # "Aug 19" — the phone's date chip, with the year only when it is not this
  # one, so a day from last year is never mistaken for this year's.
  def day_chip_label(date)
    l(date, format: date.year == Current.today.year ? "%b %-d" : "%b %-d, %Y")
  end

  # What the phone's detail popup says about an adjustment or a clock change,
  # carried on the thing a finger taps (SPEC §8.3.7): the kind as an eyebrow, the
  # name, when, and the rows under the rule. The strings are the ones the
  # desktop's hover card is built from, so the card and the popup cannot
  # disagree; the browser puts them in as text and fetches nothing.
  def phone_detail(family:, name:, when_text:, rows:)
    { data: { detail_family: family, detail_name: name, detail_when: when_text, detail_rows: rows.to_json } }
  end

  # The phone tree's tap: opens the popup on click, or on Enter for a keyboard.
  PHONE_DETAIL_ACTION = "click->day-phone#openDetail keydown.enter->day-phone#openDetail".freeze
end
