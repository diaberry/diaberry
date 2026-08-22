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

  def age_chip
    age = Current.user.age
    age && "#{age} years old"
  end

  def type_chip
    label = Current.user.type_label
    return nil if label.blank?
    year = Current.user.diagnosis_year
    year ? "#{label}, diagnosed #{year}" : label
  end
end
