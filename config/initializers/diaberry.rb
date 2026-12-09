module Diaberry
  # The tab strip, in order (SPEC §7.2).
  TABS = [
    { key: :diary,        label: "Diary",        path: :diary_path },
    { key: :patterns,     label: "Patterns",     path: :patterns_path },
    { key: :therapy,      label: "Therapy",      path: :therapy_path },
    { key: :appointments, label: "Appointments", path: :appointment_desk_path },
    { key: :reports,      label: "Reports",      path: :reports_path }
  ].freeze

  VERSION = Rails.root.join("VERSION").then { |f| f.exist? ? f.read.strip : "0.0.0" }

  # Where "Tell us what's missing" goes (SPEC §8.11.9): the project's issues
  # page. The one place the app writes the repository's address, so it is the
  # one line to change when the repository moves. A plain link the reader
  # follows in a new tab; the app itself never requests it.
  ISSUES_URL = "https://github.com/diaberry/diaberry/issues"

  # Where "Read the handbook" goes (SPEC §8.8 item 6c): the handbook on the
  # project's site, and only that. Nobody answers anyone there, so no label that
  # points at it promises one. The one place the app writes the site's address,
  # so the one line to change when it moves; a plain link the reader follows in
  # a new tab, which the app itself never requests. (The constant keeps the name
  # it had when the page was called the docs.)
  DOCS_URL = "https://diaberry.org/handbook"

  # The address this instance answers on, and the one every link and every
  # upload target is built from (SPEC §6.6). Read in three places that must
  # agree: the setup link, the recovery link, and the address an AID uploads to.
  def self.origin = ENV.fetch("APP_ORIGIN") { "http://localhost:3000" }

  # How long one sign-in is worth (SPEC §6.1). Read in two places that must
  # agree: the cookie's own expiry, set in config/initializers/session_store.rb,
  # and Device::MAX_AGE, which is what actually decides on every request. The
  # cookie is a ticket; the row is the gate. Defined here because an initializer
  # cannot reach into app/ at boot.
  SESSION_MAX_AGE = 30.days

  # Whether the setup wizard and the claim flow need a link minted over SSH
  # (SPEC §6.1). On in production, where the address is public and a stranger
  # could otherwise answer the six questions first; off everywhere else, where
  # the wizard is the front door you develop against. DIABERRY_GATED_SETUP
  # overrides: the installer sets it to false in tailscale mode, where there
  # is no public address and no Certificate Transparency entry — a link there
  # is ceremony without threat.
  mattr_accessor :gated_setup, default:
    if ENV["DIABERRY_GATED_SETUP"].present?
      ENV["DIABERRY_GATED_SETUP"] != "false"
    else
      Rails.env.production?
    end

  # A way in for a deployment with no terminal to print the setup link on, such
  # as a one-click template (SPEC §6.1). A host that cannot show the log hands
  # the owner a long random code in its own settings page instead, and the
  # closed door grows a box to paste it into. Set, it is a second key to the
  # same lock: it opens the wizard for the same half hour and dies the same
  # moment, when the account is claimed. Not set, which is every install the
  # installer makes, nothing here exists and the closed door is the one it was.
  #
  # A short code is no lock, so one under SETUP_CODE_MIN_LENGTH is treated as if
  # it were not set (and the boot log says so, SetupLink.announce).
  SETUP_CODE_MIN_LENGTH = 16

  def self.setup_code_from(value)
    code = value.to_s.strip
    code if code.length >= SETUP_CODE_MIN_LENGTH
  end

  mattr_accessor :setup_code, default: setup_code_from(ENV["SETUP_CODE"])

  # Whether Railway is the host. It puts the ids of the project, the service and
  # the environment into every service it runs, and nothing else does, so this
  # is how the closed door knows to say where Railway keeps the code. Wording
  # only: nothing is requested, and nothing here opens or closes the door.
  def self.railway? = ENV["RAILWAY_PROJECT_ID"].present?
end
