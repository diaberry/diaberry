module Diaberry
  # The tab strip, in order (PLAN §7.2).
  TABS = [
    { key: :diary,        label: "Diary",        path: :diary_path },
    { key: :patterns,     label: "Patterns",     path: :patterns_path },
    { key: :appointments, label: "Appointments", path: :appointment_desk_path },
    { key: :reports,      label: "Reports",      path: :reports_path }
  ].freeze

  VERSION = Rails.root.join("VERSION").then { |f| f.exist? ? f.read.strip : "0.0.0" }
end
