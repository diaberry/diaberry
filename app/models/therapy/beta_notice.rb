module Therapy
  # "Can't find a setting that's on your phone?" — the notice on the Loop and
  # AndroidAPS sheets saying their settings lists are in beta (SPEC §8.11.9).
  #
  # **What it claims, and why only that.** The two lists were written from the
  # apps' own source (the headers of `Trees::Loop` and `Trees::Androidaps` say
  # which release), and `lib/reference/BEACON-DATA.md` records no Loop or
  # AndroidAPS run on a real phone. So "beta" is said about the *list*, which is
  # what can look wrong on this page, and nothing here says anything about
  # uploads. Trio is not named and never sees this: its uploads were recorded off
  # a real phone, and the notice would be a claim with nothing under it.
  #
  # **It stays until it is closed**, on the sheet it was closed on. Switching app
  # makes a new sheet (§8.11.8), and a new app's list has its own claim to make.
  class BetaNotice
    APPS = %w[loop androidaps].freeze

    def initialize(sheet)
      @sheet = sheet
    end

    def show? = APPS.include?(sheet.aid_app) && sheet.beta_notice_closed_at.nil?

    # `update_column`: closing a notice is not an edit to the sheet, and nothing
    # that keys on the sheet's `updated_at` should notice it.
    def close!
      sheet.update_column(:beta_notice_closed_at, Time.current) if show?
    end

    def app = sheet.label

    def title = "Can't find a setting that's on your phone?"

    def body
      "That's not you. We probably haven't added it yet, because Therapy for #{app} is in beta. " \
        "Tell us what's missing or looks wrong, and we'll consider adding it."
    end

    def tell_us = "Tell us what's missing"

    def url = Diaberry::ISSUES_URL

    private

    attr_reader :sheet
  end
end
