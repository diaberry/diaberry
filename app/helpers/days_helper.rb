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
end
