module ApplicationHelper
  # The berry: a green disc with a paper-coloured star, from the prototype.
  def berry_mark(size = 38, ring: nil)
    render "shared/berry", size: size, ring: ring
  end

  def avatar_for(user, size: 34, decorative: false)
    name = user&.name.presence || "You"
    if user&.avatar&.attached?
      image_tag user.avatar.variant(resize_to_fill: [ size * 2, size * 2 ]),
                class: "photo photo--#{size}", alt: "", aria: { hidden: true }
    else
      render "shared/initials_avatar", name: name, size: size, decorative: decorative
    end
  end

  # The window params every multi-day screen carries between tabs.
  def window_params
    return {} unless defined?(@window) && @window
    @window.to_params
  end

  def tag_query(**overrides)
    window_params.merge(overrides)
  end

  # A stacked proportional bar, drawn as SVG so no inline CSS is needed.
  # `segments` is an array of [flex, fill] pairs.
  # One proportional pill: a single fill, rounded at both ends.
  def pill_bar(percent, fill, height: 10)
    render "shared/pill_bar", percent: percent.to_f.clamp(0, 100), fill: fill, height: height
  end

  # `tween:` names a bar whose segments should slide when they change between
  # one render and the next, the way the prototype's do.
  def stacked_bar(segments, height: 9, rounded: true, label: nil, tween: nil)
    total = segments.sum { |s| s[0].to_f }
    render "shared/stacked_bar",
           segments: segments, total: total, height: height,
           rounded: rounded, label: label, tween: tween
  end

  # Formatting in a unit that is not the signed-in user's — onboarding has no
  # user yet, and reports render in whatever the report was made with.
  def glucose_in(mgdl, units, with_unit: false)
    Glucose::Units.format(mgdl, units: units, with_unit: with_unit)
  end

  def glucose(mgdl, with_unit: false)
    Glucose::Units.format(mgdl, units: Current.user&.units || Glucose::Units::MMOL, with_unit: with_unit)
  end

  def unit_label
    Glucose::Units.label(Current.user&.units || Glucose::Units::MMOL)
  end

  def units_1dp(value)
    return "—" if value.nil?
    format("%.1f", value)
  end

  def pct(value, precision: 0)
    return "—" if value.nil?
    "#{number_with_precision(value, precision: precision)}%"
  end
end
