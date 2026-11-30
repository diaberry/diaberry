# The onboarding tour's one write (SPEC §8.13): it is over for this person,
# because they finished it, said they already know how it works, or left it
# halfway. The browser asks for it by submitting a form, so Turbo makes the
# request and nothing in the tour fetches.
class TourController < ApplicationController
  def update
    Current.user.update!(tour_finished_at: Time.current) if Current.user.tour_finished_at.nil?

    # The closing screen's button: their own Diary, whichever page the tour was
    # started from. A redirect, so the visit that follows draws it fresh.
    return redirect_to root_path, status: :see_other if params[:to] == "diary"

    respond_to do |format|
      format.turbo_stream # tour/update.turbo_stream.erb
      format.html { redirect_back fallback_location: root_path }
    end
  end
end
