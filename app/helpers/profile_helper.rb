module ProfileHelper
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
