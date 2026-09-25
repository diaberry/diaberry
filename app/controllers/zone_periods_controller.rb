# Saving a trip or a move from the time zone window, changing a trip's
# dates, removing one, and undoing the latest move (SPEC §3.23, §8.8). Every
# one of them files the days it reaches again (`Zones::Change`) and answers
# with the Profile section, in its frame.
class ZonePeriodsController < ApplicationController
  include ProfilePage

  def create = save

  def update = save

  # A trip is removed; a home can only be the latest move, undone.
  def destroy
    period = ZonePeriod.find(params[:id])
    if period.trip?
      Zones::Change.remove_trip(period)
    else
      Zones::Change.undo_move(period)
    end
    redirect_to profile_path
  end

  private

  # Save is only offered once the draft is ready, so a refusal here is a
  # draft that went stale under it — another tab's trip, a move since. The
  # window comes back with the problem in its footer.
  def save
    draft = Zones::Draft.of(params.fetch(:tz, {}).permit(*Zones::Draft::KEYS))
    if Zones::Change.save(draft)
      redirect_to profile_path
    else
      @zone_draft = draft
      load_profile_page
      render "profile/show", status: :unprocessable_entity
    end
  end
end
