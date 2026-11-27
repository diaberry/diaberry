# The two places Diaberry points a reader outside itself: the documentation and
# the issue form on GitHub (SPEC §8.8 item 7, §6.5). Every outbound link the
# app draws is built here, so what leaves the server in one of them can be read
# in one file.
#
# **The app never requests either address.** They are `href`s on a link the
# reader may follow, in a new tab, with `noopener noreferrer`; there is no
# fetch, no redirect endpoint and no count of clicks (precedent: the Therapy
# beta notice, §8.11.9).
#
# **What the issue form is told is two things, and only two**: the version
# string About prints, and the name of the screen the link was on. Never the
# host, the origin, the path, a user, a device or a reading — an issue is
# public. The keyword list below is closed on purpose: there is no way to hand
# `report_url` a third value, so nobody can add one by accident.
module Help
  # The issue form's file under .github/ISSUE_TEMPLATE/. GitHub reads a field's
  # `id` as the name of its query parameter, which is why `version` and `screen`
  # are named as they are there.
  REPORT_TEMPLATE = "bug_report.yml".freeze

  def self.docs_url = Diaberry::DOCS_URL

  # The form, prefilled with the edition and version exactly as About prints
  # them ("Stable version 3.0.3") and, when the caller names one, the screen.
  def self.report_url(screen: nil, status: Updater::Status.read)
    form_url(version: "#{status.edition} #{Diaberry::VERSION}", screen: screen)
  end

  # The form with nothing filled in, for the pages that are plain files and so
  # cannot know the version (the 500 page, SPEC §7.8).
  def self.report_form_url = form_url

  def self.form_url(**prefill)
    "#{Diaberry::ISSUES_URL}/new?" + { template: REPORT_TEMPLATE, **prefill }.compact.to_query
  end
  private_class_method :form_url
end
