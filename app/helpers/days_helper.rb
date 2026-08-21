module DaysHelper
  # "Today", "Yesterday", or "Tue, 18 Aug" — the prototype's own labelling for
  # a single day.
  def day_label(date)
    return "Today" if date == Current.today
    return "Yesterday" if date == Current.today - 1

    suffix = date.year == Current.today.year ? "" : ", #{date.year}"
    "#{date.strftime('%a')}, #{date.day} #{Window::MONTHS[date.month - 1]}#{suffix}"
  end
end
