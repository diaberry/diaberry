module Diaberry
  # The tab strip, in order (SPEC §7.2).
  TABS = [
    { key: :diary,        label: "Diary",        path: :diary_path },
    { key: :patterns,     label: "Patterns",     path: :patterns_path },
    { key: :appointments, label: "Appointments", path: :appointment_desk_path },
    { key: :reports,      label: "Reports",      path: :reports_path }
  ].freeze

  VERSION = Rails.root.join("VERSION").then { |f| f.exist? ? f.read.strip : "0.0.0" }

  # Whether the setup wizard and the claim flow need a link minted over SSH
  # (SPEC §6.1). On in production, where the address is public and a stranger
  # could otherwise answer the six questions first; off everywhere else, where
  # the wizard is the front door you develop against.
  mattr_accessor :gated_setup, default: Rails.env.production?
end
