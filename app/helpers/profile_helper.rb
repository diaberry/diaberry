module ProfileHelper
  # The range selects step by a tenth of a mmol, or a whole mg/dL, inside the
  # bounds from SPEC §8.1.
  def range_options(edge, user)
    bounds = edge == :low ? Glucose::Units.low_bounds_mgdl : Glucose::Units.high_bounds_mgdl
    step = Glucose::Units.step_mgdl(user.units)

    values = []
    value = bounds.begin
    while value <= bounds.end + 0.001
      values << Glucose::Units.display(value, units: user.units)
      value += step
    end
    values.uniq.map { [ "#{it} #{Glucose::Units.label(user.units)}", it ] }
  end

  # "Safari · 100.64.0.3 · Active 2 hours ago" — what a device was read with,
  # where from, and when it last asked for a page. There is no city here on
  # purpose: turning an address into a place needs either a request to somebody
  # else's server or a geo database in the repo, and this app makes neither
  # (SPEC §6.1, §7.4). On a tailnet or a home LAN the address is the more useful
  # half anyway.
  def device_line(device)
    [ device.browser, device.ip_address, device_seen(device) ].compact_blank.join(" · ")
  end

  # "Active now", "Active 20 minutes ago", "Active 3 days ago". Its own words
  # rather than time_ago_in_words, which says "about 2 hours" — an approximation
  # about an approximation, in the one list where a person is reading the times
  # closely.
  def device_seen(device)
    return "Active now" if device.active_now?

    ago = Time.current - device.last_seen_at
    unit, size =
      case ago
      when ...1.hour then [ "minute", 1.minute ]
      when ...1.day  then [ "hour", 1.hour ]
      else                [ "day", 1.day ]
      end
    "Active #{pluralize([ (ago / size).floor, 1 ].max, unit)} ago"
  end

  # The design prints an address without its scheme: that is what a person
  # reads out loud, and what they would type.
  def without_scheme(url) = url.to_s.sub(%r{\Ahttps?://}, "")

  # A person wears their photo or their initials; a device wears its kind.
  def share_avatar(share)
    return render("shared/initials_avatar", name: share.name, size: 34) if share.person? && !share.photo.attached?

    if share.person?
      image_tag photo_at(share.photo, 34), class: "photo photo--34", alt: "", aria: { hidden: true }
    else
      tag.span(class: "icon-tile icon-tile--34", title: "A #{share.icon}") do
        render "shared/icons/#{share.icon}"
      end
    end
  end

  def export_span = params[:span].presence_in(ExportController::SPANS.keys) || "90"

  def export_range_sentence(holdings)
    return "Nothing stored yet." if holdings[:days].zero?

    if export_span == "all"
      "Everything you have: #{number_with_delimiter holdings[:readings]} readings, " \
        "#{l holdings[:first], format: '%-d %b %Y'} to #{l holdings[:last], format: '%-d %b %Y'}."
    else
      from = [ Current.today - (export_span.to_i - 1), holdings[:first] ].max
      "From #{l from, format: '%-d %b %Y'} to #{l holdings[:last], format: '%-d %b %Y'}."
    end
  end
end
