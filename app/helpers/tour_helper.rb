# Who is shown the onboarding tour, and where (SPEC §8.13).
module TourHelper
  # The popup is drawn, bottom-right, on every screen the app layout draws.
  # Decided on the server so a phone is never sent any of it (§7.5 does the same
  # for the install banner); a small window or a touch screen is the
  # stylesheet's call.
  def show_tour?
    Tour.offered?(user: Current.user, user_agent: request.user_agent)
  end

  # Allowed to see the tour, finished or not. Profile's "Restart the tour" is
  # drawn for this, so it exists for the person who has already been through.
  def tour_available?
    Tour.available?(user: Current.user, user_agent: request.user_agent)
  end

  # The tour's container is in the page: for the popup, and on Profile for the
  # restart that needs somewhere to bring the card back to. Nowhere else — a
  # screen that has nothing to say about the tour carries no trace of it.
  def render_tour?
    show_tour? || (controller_name == "profile" && tour_available?)
  end

  def tour_first_name = Tour.first_name(Current.user)

  # Whether this account's Therapy sheet has been started. The Therapy step has
  # one more sentence for one that has not (it can start today, no readings
  # needed). Read, never made: `Therapy::Sheet.current` creates a sheet, and this
  # is drawn on a GET of the Diary.
  def tour_sheet_started?
    app = Current.user&.aid_app
    app.present? && Therapy::Sheet.where(aid_app: app).where.not(started_on: nil).exists?
  end

  # The tour's own addresses. The page they are drawn on may be looking at a
  # period, and the window it carries would be added to every one of them
  # (SPEC §8.0): the tour has no use for it, and the stage is the same page
  # whatever the period.
  def tour_screen_address(name) = tour_screen_path(name, length: nil, start: nil)

  def tour_end_path(**options) = tour_path(length: nil, start: nil, **options)
end
