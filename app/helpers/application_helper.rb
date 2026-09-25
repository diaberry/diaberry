module ApplicationHelper
  # The berry: a green disc with a paper-coloured star, from the design.
  # `from_ring` makes the progress ring travel from the step before rather than
  # appearing at its new length.
  def berry_mark(size = 38, ring: nil, from_ring: nil)
    render "shared/berry", size: size, ring: ring, from_ring: from_ring
  end

  def avatar_for(user, size: 34, decorative: false)
    name = user&.name.presence || "You"
    if user&.avatar&.attached?
      render "shared/photo", attachment: user.avatar, name: name, size: size
    else
      render "shared/initials_avatar", name: name, size: size, decorative: decorative
    end
  end

  def on_profile? = current_page?(profile_path)

  # The date a moment happened on, as the person lived it (SPEC §4.4): its
  # UTC date put anything just after local midnight on the day before.
  def local_date(time) = Current.zones.day_of(time)

  # The one line above the card (SPEC §7.2). The newest reading is fetched only
  # on a green light, because that is the only case that can ask about it - so
  # every other page pays nothing, and a green one pays one index seek.
  def status_line
    return nil if Current.user.nil?

    light = Current.loop_light
    Beacon::StatusLine.for(
      user: Current.user, light: light, on_profile: on_profile?,
      latest_reading: (GlucoseReading.order(measured_at: :desc).first if light.green?),
      unseen_answers: unseen_answers
    )
  end

  # Empty on Patterns: a line pointing at the page you are already on is noise,
  # and opening it is what marks them read (SPEC §8.4.3).
  def unseen_answers
    return [] if controller_name == "patterns"
    Experiment.unseen.pluck(:text)
  end

  # The owner's name, for the pages a link opens. Their photo is never sent -
  # an invite that leaked would otherwise carry a picture of them (SPEC §8.10).
  def owner_name = User.sole_user&.name.presence || "Someone"

  def owner_first = User.sole_user&.first_name.presence || "them"

  # The window params every multi-day screen carries between tabs.
  def window_params
    return {} unless defined?(@window) && @window
    @window.to_params
  end

  # A stacked proportional bar, drawn as SVG so no inline CSS is needed.
  # `segments` is an array of [flex, fill] pairs.
  # One proportional pill: a single fill, rounded at both ends.
  def pill_bar(percent, fill, height: 10)
    render "shared/pill_bar", percent: percent.to_f.clamp(0, 100), fill: fill, height: height
  end

  def stacked_bar(segments, height: 9, rounded: true, label: nil)
    total = segments.sum { |s| s[0].to_f }
    render "shared/stacked_bar",
           segments: segments, total: total, height: height,
           rounded: rounded, label: label
  end

  # A square variant where the machine can make one, the original where it
  # cannot (see Avatar.resizes?).
  # A path, not the model itself. Handing `image_tag` the model sends it through
  # `url_for`, which folds in `default_url_options` — so the diary's window rode
  # along in the query string and the same photo had a different URL on every
  # period. Nothing about a photo depends on which fortnight is on screen, and a
  # URL that keeps changing is a cache that never hits: the browser fetched the
  # photo afresh on every move through the calendar, which is a great many more
  # chances to land on the one that fails. The keys come from the window itself
  # so this cannot drift from what `default_url_options` puts in.
  def photo_at(attachment_or_blob, size)
    subject = Avatar.resizes? ? attachment_or_blob.variant(resize_to_fill: [ size * 2, size * 2 ]) : attachment_or_blob
    polymorphic_path(subject, **window_params.keys.index_with(nil).symbolize_keys)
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

  def pct(value, precision: 0)
    return "—" if value.nil?
    "#{number_with_precision(value, precision: precision)}%"
  end
end
