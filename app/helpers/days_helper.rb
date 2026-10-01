module DaysHelper
  # "Today", "Yesterday", or "Tue, 18 Aug" — the design's own labelling for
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
